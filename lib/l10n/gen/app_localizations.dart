import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_it.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('it'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In de, this message translates to:
  /// **'ToDo Planer'**
  String get appTitle;

  /// No description provided for @cancel.
  ///
  /// In de, this message translates to:
  /// **'Abbrechen'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In de, this message translates to:
  /// **'Speichern'**
  String get save;

  /// No description provided for @delete.
  ///
  /// In de, this message translates to:
  /// **'Löschen'**
  String get delete;

  /// No description provided for @undo.
  ///
  /// In de, this message translates to:
  /// **'Rückgängig'**
  String get undo;

  /// No description provided for @add.
  ///
  /// In de, this message translates to:
  /// **'Hinzufügen'**
  String get add;

  /// No description provided for @added.
  ///
  /// In de, this message translates to:
  /// **'Hinzugefügt'**
  String get added;

  /// No description provided for @saved.
  ///
  /// In de, this message translates to:
  /// **'Gespeichert'**
  String get saved;

  /// No description provided for @itemGone.
  ///
  /// In de, this message translates to:
  /// **'Dieser Eintrag wurde inzwischen gelöscht.'**
  String get itemGone;

  /// No description provided for @back.
  ///
  /// In de, this message translates to:
  /// **'Zurück'**
  String get back;

  /// No description provided for @all.
  ///
  /// In de, this message translates to:
  /// **'Alle'**
  String get all;

  /// No description provided for @name.
  ///
  /// In de, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @color.
  ///
  /// In de, this message translates to:
  /// **'Farbe'**
  String get color;

  /// No description provided for @customColor.
  ///
  /// In de, this message translates to:
  /// **'Eigene Farbe'**
  String get customColor;

  /// No description provided for @chooseCustomColor.
  ///
  /// In de, this message translates to:
  /// **'Eigene Farbe wählen'**
  String get chooseCustomColor;

  /// No description provided for @apply.
  ///
  /// In de, this message translates to:
  /// **'Übernehmen'**
  String get apply;

  /// No description provided for @hue.
  ///
  /// In de, this message translates to:
  /// **'Farbton'**
  String get hue;

  /// No description provided for @saturation.
  ///
  /// In de, this message translates to:
  /// **'Sättigung'**
  String get saturation;

  /// No description provided for @brightness.
  ///
  /// In de, this message translates to:
  /// **'Helligkeit'**
  String get brightness;

  /// No description provided for @none.
  ///
  /// In de, this message translates to:
  /// **'Keine'**
  String get none;

  /// No description provided for @timeNone.
  ///
  /// In de, this message translates to:
  /// **'Ohne'**
  String get timeNone;

  /// No description provided for @done.
  ///
  /// In de, this message translates to:
  /// **'Erledigt'**
  String get done;

  /// No description provided for @reopened.
  ///
  /// In de, this message translates to:
  /// **'Wieder offen'**
  String get reopened;

  /// No description provided for @moreOptions.
  ///
  /// In de, this message translates to:
  /// **'Weitere Optionen'**
  String get moreOptions;

  /// No description provided for @mainNavigation.
  ///
  /// In de, this message translates to:
  /// **'Hauptnavigation'**
  String get mainNavigation;

  /// No description provided for @navTasks.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben'**
  String get navTasks;

  /// No description provided for @navCalendar.
  ///
  /// In de, this message translates to:
  /// **'Kalender'**
  String get navCalendar;

  /// No description provided for @navWeek.
  ///
  /// In de, this message translates to:
  /// **'Woche'**
  String get navWeek;

  /// No description provided for @navStats.
  ///
  /// In de, this message translates to:
  /// **'Statistik'**
  String get navStats;

  /// No description provided for @navSettings.
  ///
  /// In de, this message translates to:
  /// **'Optionen'**
  String get navSettings;

  /// No description provided for @weeklyPlan.
  ///
  /// In de, this message translates to:
  /// **'Wochenplan'**
  String get weeklyPlan;

  /// No description provided for @statistics.
  ///
  /// In de, this message translates to:
  /// **'Statistik'**
  String get statistics;

  /// No description provided for @settings.
  ///
  /// In de, this message translates to:
  /// **'Einstellungen'**
  String get settings;

  /// No description provided for @welcome.
  ///
  /// In de, this message translates to:
  /// **'Willkommen'**
  String get welcome;

  /// No description provided for @setupLead.
  ///
  /// In de, this message translates to:
  /// **'Wo sollen deine Aufgaben gespeichert werden?'**
  String get setupLead;

  /// No description provided for @setupCloudText.
  ///
  /// In de, this message translates to:
  /// **'Eigene kostenlose Supabase-Datenbank. Handy und PC bleiben gleich, auch offline nutzbar.'**
  String get setupCloudText;

  /// No description provided for @setupLocalTitle.
  ///
  /// In de, this message translates to:
  /// **'Nur auf diesem Gerät'**
  String get setupLocalTitle;

  /// No description provided for @setupLocalText.
  ///
  /// In de, this message translates to:
  /// **'Kein Konto, keine Einrichtung. Später in den Optionen umstellbar.'**
  String get setupLocalText;

  /// No description provided for @languageBoth.
  ///
  /// In de, this message translates to:
  /// **'Sprache · Language'**
  String get languageBoth;

  /// No description provided for @connectDb.
  ///
  /// In de, this message translates to:
  /// **'Datenbank verbinden'**
  String get connectDb;

  /// No description provided for @connectOtherDb.
  ///
  /// In de, this message translates to:
  /// **'Andere Datenbank verbinden'**
  String get connectOtherDb;

  /// No description provided for @openSupabase.
  ///
  /// In de, this message translates to:
  /// **'supabase.com öffnen'**
  String get openSupabase;

  /// No description provided for @connectExistingLead.
  ///
  /// In de, this message translates to:
  /// **'Dein Konto liegt in deiner eigenen Datenbank. Damit dich dieses Gerät anmelden kann, braucht es zuerst ihre <b>Project URL</b> und den <b>Publishable Key</b> – dieselben wie auf deinem ersten Gerät. Beide stehen in deinem Supabase-Projekt.'**
  String get connectExistingLead;

  /// No description provided for @copySql.
  ///
  /// In de, this message translates to:
  /// **'SQL kopieren'**
  String get copySql;

  /// No description provided for @sqlCopied.
  ///
  /// In de, this message translates to:
  /// **'SQL kopiert – jetzt im SQL Editor einfügen'**
  String get sqlCopied;

  /// No description provided for @connect.
  ///
  /// In de, this message translates to:
  /// **'Verbinden'**
  String get connect;

  /// No description provided for @connecting.
  ///
  /// In de, this message translates to:
  /// **'Verbinde …'**
  String get connecting;

  /// No description provided for @setupStep1.
  ///
  /// In de, this message translates to:
  /// **'Auf <b>supabase.com</b> kostenlos registrieren und ein <b>neues Projekt</b> anlegen.'**
  String get setupStep1;

  /// No description provided for @setupStep2.
  ///
  /// In de, this message translates to:
  /// **'Im Projekt <b>SQL Editor</b> öffnen, das SQL einfügen und auf <b>Run</b> tippen. Damit werden die Tabellen angelegt.'**
  String get setupStep2;

  /// No description provided for @setupStep3.
  ///
  /// In de, this message translates to:
  /// **'<b>Project URL</b>: oben im Projekt auf <b>Connect</b> tippen oder <b>Project Settings → Data API</b> öffnen. Sie sieht so aus: https://abcdefgh.supabase.co – der Teil vor „.supabase.co“ ist die <b>Project ID</b> (Project Settings → General). <b>Publishable Key</b>: unter <b>Project Settings → API Keys</b>, beginnt mit sb_publishable_. Beides kopieren und unten einfügen.'**
  String get setupStep3;

  /// No description provided for @setupStep4.
  ///
  /// In de, this message translates to:
  /// **'Nach deiner Registrierung: <b>Authentication → Sign In / Providers</b> → <b>„Allow new users to sign up“</b> ausschalten. Dann kann sich niemand sonst ein Konto in deiner Datenbank anlegen.'**
  String get setupStep4;

  /// No description provided for @secretNote.
  ///
  /// In de, this message translates to:
  /// **'Niemals den <b>Secret Key</b> (service_role) eingeben – der gehört nicht in eine App.'**
  String get secretNote;

  /// No description provided for @projectUrl.
  ///
  /// In de, this message translates to:
  /// **'Project URL'**
  String get projectUrl;

  /// No description provided for @publishableKey.
  ///
  /// In de, this message translates to:
  /// **'Publishable Key'**
  String get publishableKey;

  /// No description provided for @projectUrlHint.
  ///
  /// In de, this message translates to:
  /// **'https://abcdefgh.supabase.co'**
  String get projectUrlHint;

  /// No description provided for @publishableKeyHint.
  ///
  /// In de, this message translates to:
  /// **'sb_publishable_…'**
  String get publishableKeyHint;

  /// No description provided for @errUrl.
  ///
  /// In de, this message translates to:
  /// **'Die Project URL sieht so aus: https://abcdefgh.supabase.co'**
  String get errUrl;

  /// No description provided for @errKeyFormat.
  ///
  /// In de, this message translates to:
  /// **'Der Key beginnt mit „sb_publishable_“ (oder bei älteren Projekten mit „eyJ“).'**
  String get errKeyFormat;

  /// No description provided for @errSecretKey.
  ///
  /// In de, this message translates to:
  /// **'Das ist der geheime Schlüssel. Bitte den Publishable Key nehmen.'**
  String get errSecretKey;

  /// No description provided for @errNoConnection.
  ///
  /// In de, this message translates to:
  /// **'Keine Verbindung. Stimmt die URL und wurde das SQL ausgeführt?'**
  String get errNoConnection;

  /// No description provided for @connectedTo.
  ///
  /// In de, this message translates to:
  /// **'Verbunden mit {host}'**
  String connectedTo(String host);

  /// No description provided for @signIn.
  ///
  /// In de, this message translates to:
  /// **'Anmelden'**
  String get signIn;

  /// No description provided for @signUp.
  ///
  /// In de, this message translates to:
  /// **'Registrieren'**
  String get signUp;

  /// No description provided for @createAccount.
  ///
  /// In de, this message translates to:
  /// **'Konto erstellen'**
  String get createAccount;

  /// No description provided for @haveAccount.
  ///
  /// In de, this message translates to:
  /// **'Ich habe schon ein Konto'**
  String get haveAccount;

  /// No description provided for @email.
  ///
  /// In de, this message translates to:
  /// **'E-Mail'**
  String get email;

  /// No description provided for @password.
  ///
  /// In de, this message translates to:
  /// **'Passwort'**
  String get password;

  /// No description provided for @showPassword.
  ///
  /// In de, this message translates to:
  /// **'Passwort anzeigen'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In de, this message translates to:
  /// **'Passwort verbergen'**
  String get hidePassword;

  /// No description provided for @errEmail.
  ///
  /// In de, this message translates to:
  /// **'Bitte gib eine gültige E-Mail-Adresse ein.'**
  String get errEmail;

  /// No description provided for @errPassword.
  ///
  /// In de, this message translates to:
  /// **'Bitte gib dein Passwort ein.'**
  String get errPassword;

  /// No description provided for @errPasswordShort.
  ///
  /// In de, this message translates to:
  /// **'Das Passwort braucht mindestens 6 Zeichen.'**
  String get errPasswordShort;

  /// No description provided for @errPasswordLong.
  ///
  /// In de, this message translates to:
  /// **'Das Passwort ist zu lang (höchstens 72 Zeichen).'**
  String get errPasswordLong;

  /// No description provided for @errWrongLogin.
  ///
  /// In de, this message translates to:
  /// **'E-Mail oder Passwort ist falsch.'**
  String get errWrongLogin;

  /// No description provided for @accountCreatedHint.
  ///
  /// In de, this message translates to:
  /// **'Konto erstellt. Jetzt in Supabase „Allow new users to sign up“ ausschalten.'**
  String get accountCreatedHint;

  /// No description provided for @confirmEmailHint.
  ///
  /// In de, this message translates to:
  /// **'Fast geschafft: Bitte bestätige deine E-Mail-Adresse über den Link in der Mail und melde dich dann an.'**
  String get confirmEmailHint;

  /// No description provided for @errNetwork.
  ///
  /// In de, this message translates to:
  /// **'Keine Verbindung zum Server. Bitte prüfe deine Internetverbindung.'**
  String get errNetwork;

  /// No description provided for @errEmailNotConfirmed.
  ///
  /// In de, this message translates to:
  /// **'Bitte bestätige zuerst deine E-Mail-Adresse (Link in der Bestätigungs-Mail).'**
  String get errEmailNotConfirmed;

  /// No description provided for @errAccountExists.
  ///
  /// In de, this message translates to:
  /// **'Für diese E-Mail-Adresse gibt es bereits ein Konto. Bitte melde dich an.'**
  String get errAccountExists;

  /// No description provided for @errWeakPassword.
  ///
  /// In de, this message translates to:
  /// **'Das Passwort ist zu schwach. Verwende mindestens 6 Zeichen.'**
  String get errWeakPassword;

  /// No description provided for @errRateLimit.
  ///
  /// In de, this message translates to:
  /// **'Zu viele Versuche. Bitte warte kurz und versuche es dann erneut.'**
  String get errRateLimit;

  /// No description provided for @errSignupDisabled.
  ///
  /// In de, this message translates to:
  /// **'Registrierung ist in dieser Datenbank ausgeschaltet.'**
  String get errSignupDisabled;

  /// No description provided for @errSessionExpired.
  ///
  /// In de, this message translates to:
  /// **'Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.'**
  String get errSessionExpired;

  /// No description provided for @errAuthGeneric.
  ///
  /// In de, this message translates to:
  /// **'Anmeldung fehlgeschlagen: {message}'**
  String errAuthGeneric(String message);

  /// No description provided for @errNoPermission.
  ///
  /// In de, this message translates to:
  /// **'Keine Berechtigung für diese Aktion. Bitte melde dich erneut an.'**
  String get errNoPermission;

  /// No description provided for @errTableMissing.
  ///
  /// In de, this message translates to:
  /// **'In der Datenbank fehlen Tabellen. Bitte das SQL aus der Einrichtung noch einmal ausführen.'**
  String get errTableMissing;

  /// No description provided for @errDbGeneric.
  ///
  /// In de, this message translates to:
  /// **'Datenbankfehler: {message}'**
  String errDbGeneric(String message);

  /// No description provided for @errUnexpected.
  ///
  /// In de, this message translates to:
  /// **'Unerwarteter Fehler. Bitte versuche es erneut.'**
  String get errUnexpected;

  /// No description provided for @today.
  ///
  /// In de, this message translates to:
  /// **'Heute'**
  String get today;

  /// No description provided for @tomorrow.
  ///
  /// In de, this message translates to:
  /// **'Morgen'**
  String get tomorrow;

  /// No description provided for @yesterday.
  ///
  /// In de, this message translates to:
  /// **'Gestern'**
  String get yesterday;

  /// No description provided for @overdue.
  ///
  /// In de, this message translates to:
  /// **'Überfällig'**
  String get overdue;

  /// No description provided for @thisWeek.
  ///
  /// In de, this message translates to:
  /// **'Diese Woche'**
  String get thisWeek;

  /// No description provided for @later.
  ///
  /// In de, this message translates to:
  /// **'Später'**
  String get later;

  /// No description provided for @sectionCount.
  ///
  /// In de, this message translates to:
  /// **'{label} ({count})'**
  String sectionCount(String label, int count);

  /// No description provided for @newTask.
  ///
  /// In de, this message translates to:
  /// **'Neue Aufgabe'**
  String get newTask;

  /// No description provided for @editTask.
  ///
  /// In de, this message translates to:
  /// **'Aufgabe bearbeiten'**
  String get editTask;

  /// No description provided for @deleteTask.
  ///
  /// In de, this message translates to:
  /// **'Aufgabe löschen'**
  String get deleteTask;

  /// No description provided for @task.
  ///
  /// In de, this message translates to:
  /// **'Aufgabe'**
  String get task;

  /// No description provided for @errTaskTitle.
  ///
  /// In de, this message translates to:
  /// **'Bitte gib ein, was zu tun ist.'**
  String get errTaskTitle;

  /// No description provided for @nothingDue.
  ///
  /// In de, this message translates to:
  /// **'Nichts fällig.'**
  String get nothingDue;

  /// No description provided for @widgetUpcoming.
  ///
  /// In de, this message translates to:
  /// **'Demnächst'**
  String get widgetUpcoming;

  /// No description provided for @widgetUntil.
  ///
  /// In de, this message translates to:
  /// **'bis: {when}'**
  String widgetUntil(String when);

  /// No description provided for @widgetNoHabits.
  ///
  /// In de, this message translates to:
  /// **'Noch keine Gewohnheiten.'**
  String get widgetNoHabits;

  /// Bildschirmleser: Gewohnheit im Widget, heute erledigt
  ///
  /// In de, this message translates to:
  /// **'{name}, heute erledigt'**
  String widgetHabitDone(String name);

  /// Bildschirmleser: Gewohnheit im Widget, heute noch offen
  ///
  /// In de, this message translates to:
  /// **'{name}, heute offen'**
  String widgetHabitOpen(String name);

  /// Letzte Zeile im Widget, wenn die Zahl der übrigen Aufgaben unbekannt ist
  ///
  /// In de, this message translates to:
  /// **'Weitere in der App'**
  String get widgetMoreInApp;

  /// Letzte Zeile im Widget, wenn nicht alle Aufgaben hineinpassen
  ///
  /// In de, this message translates to:
  /// **'+ {count} weitere'**
  String widgetMoreRows(String count);

  /// No description provided for @widgetSettings.
  ///
  /// In de, this message translates to:
  /// **'Widget einstellen'**
  String get widgetSettings;

  /// No description provided for @widgetContent.
  ///
  /// In de, this message translates to:
  /// **'Inhalt'**
  String get widgetContent;

  /// No description provided for @widgetContentHint.
  ///
  /// In de, this message translates to:
  /// **'Was das Widget zeigt'**
  String get widgetContentHint;

  /// No description provided for @widgetRange.
  ///
  /// In de, this message translates to:
  /// **'Zeitraum'**
  String get widgetRange;

  /// No description provided for @widgetRangeHint.
  ///
  /// In de, this message translates to:
  /// **'Wie weit in die Zukunft'**
  String get widgetRangeHint;

  /// No description provided for @widgetRange3d.
  ///
  /// In de, this message translates to:
  /// **'3 Tage'**
  String get widgetRange3d;

  /// No description provided for @widgetRange1w.
  ///
  /// In de, this message translates to:
  /// **'1 Woche'**
  String get widgetRange1w;

  /// No description provided for @widgetRange2w.
  ///
  /// In de, this message translates to:
  /// **'2 Wochen'**
  String get widgetRange2w;

  /// No description provided for @widgetRange1m.
  ///
  /// In de, this message translates to:
  /// **'1 Monat'**
  String get widgetRange1m;

  /// No description provided for @widgetRangeAll.
  ///
  /// In de, this message translates to:
  /// **'Alles'**
  String get widgetRangeAll;

  /// No description provided for @widgetRangeNote.
  ///
  /// In de, this message translates to:
  /// **'Überfälliges steht immer drin, egal welcher Zeitraum. Die Zahl oben zählt nur, was im Widget steht.'**
  String get widgetRangeNote;

  /// No description provided for @widgetUntilDate.
  ///
  /// In de, this message translates to:
  /// **'bis {date}'**
  String widgetUntilDate(String date);

  /// No description provided for @widgetBackground.
  ///
  /// In de, this message translates to:
  /// **'Hintergrund'**
  String get widgetBackground;

  /// No description provided for @widgetShowBackground.
  ///
  /// In de, this message translates to:
  /// **'Hintergrund anzeigen'**
  String get widgetShowBackground;

  /// No description provided for @widgetShape.
  ///
  /// In de, this message translates to:
  /// **'Form'**
  String get widgetShape;

  /// No description provided for @widgetShapeRound.
  ///
  /// In de, this message translates to:
  /// **'Rund'**
  String get widgetShapeRound;

  /// No description provided for @widgetShapeSoft.
  ///
  /// In de, this message translates to:
  /// **'Weich'**
  String get widgetShapeSoft;

  /// No description provided for @widgetShapeSquare.
  ///
  /// In de, this message translates to:
  /// **'Eckig'**
  String get widgetShapeSquare;

  /// No description provided for @widgetBgColor.
  ///
  /// In de, this message translates to:
  /// **'Hintergrundfarbe'**
  String get widgetBgColor;

  /// No description provided for @widgetTransparency.
  ///
  /// In de, this message translates to:
  /// **'Transparenz: {percent} %'**
  String widgetTransparency(int percent);

  /// No description provided for @widgetColorApp.
  ///
  /// In de, this message translates to:
  /// **'Wie App-Design'**
  String get widgetColorApp;

  /// No description provided for @widgetPreview.
  ///
  /// In de, this message translates to:
  /// **'Vorschau'**
  String get widgetPreview;

  /// No description provided for @widgetsHeading.
  ///
  /// In de, this message translates to:
  /// **'Widgets'**
  String get widgetsHeading;

  /// No description provided for @widgetCountName.
  ///
  /// In de, this message translates to:
  /// **'Heute offen'**
  String get widgetCountName;

  /// No description provided for @widgetsTapToEdit.
  ///
  /// In de, this message translates to:
  /// **'Tippen zum Einstellen'**
  String get widgetsTapToEdit;

  /// Mehrere Widgets derselben Art in Optionen → Widgets
  ///
  /// In de, this message translates to:
  /// **'{name} ({n})'**
  String widgetsNumbered(String name, int n);

  /// No description provided for @widgetsNone.
  ///
  /// In de, this message translates to:
  /// **'Noch kein Widget am Startbildschirm. Halte eine freie Stelle am Startbildschirm gedrückt und tippe auf „Widgets“.'**
  String get widgetsNone;

  /// No description provided for @widgetHint.
  ///
  /// In de, this message translates to:
  /// **'Später ändern: in der App unter Optionen → Widgets oder – wenn dein Startbildschirm das anbietet – Widget gedrückt halten und „Einstellungen“ tippen.'**
  String get widgetHint;

  /// No description provided for @nothingFound.
  ///
  /// In de, this message translates to:
  /// **'Nichts gefunden.'**
  String get nothingFound;

  /// No description provided for @noTasks.
  ///
  /// In de, this message translates to:
  /// **'Keine Aufgaben.'**
  String get noTasks;

  /// No description provided for @searchTasks.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben durchsuchen'**
  String get searchTasks;

  /// No description provided for @search.
  ///
  /// In de, this message translates to:
  /// **'Suchen'**
  String get search;

  /// No description provided for @closeSearch.
  ///
  /// In de, this message translates to:
  /// **'Suche schließen'**
  String get closeSearch;

  /// No description provided for @columns.
  ///
  /// In de, this message translates to:
  /// **'Spalten'**
  String get columns;

  /// No description provided for @columnsVisible.
  ///
  /// In de, this message translates to:
  /// **'Nebeneinander sichtbar'**
  String get columnsVisible;

  /// No description provided for @columnsPeriods.
  ///
  /// In de, this message translates to:
  /// **'Zeiträume'**
  String get columnsPeriods;

  /// No description provided for @columnsOwn.
  ///
  /// In de, this message translates to:
  /// **'Eigene Spalten'**
  String get columnsOwn;

  /// No description provided for @addColumn.
  ///
  /// In de, this message translates to:
  /// **'Spalte hinzufügen'**
  String get addColumn;

  /// No description provided for @newColumn.
  ///
  /// In de, this message translates to:
  /// **'Neue Spalte'**
  String get newColumn;

  /// No description provided for @editColumn.
  ///
  /// In de, this message translates to:
  /// **'Spalte bearbeiten'**
  String get editColumn;

  /// No description provided for @columnHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. Schule'**
  String get columnHint;

  /// No description provided for @columnStatus.
  ///
  /// In de, this message translates to:
  /// **'Status'**
  String get columnStatus;

  /// No description provided for @columnOnlyOpen.
  ///
  /// In de, this message translates to:
  /// **'Nur offene'**
  String get columnOnlyOpen;

  /// No description provided for @columnOnlyDone.
  ///
  /// In de, this message translates to:
  /// **'Nur erledigte'**
  String get columnOnlyDone;

  /// No description provided for @columnText.
  ///
  /// In de, this message translates to:
  /// **'Text enthält'**
  String get columnText;

  /// No description provided for @columnTextHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. Mathe'**
  String get columnTextHint;

  /// No description provided for @columnFilterNote.
  ///
  /// In de, this message translates to:
  /// **'Alle Filter sind freiwillig. Die Aufgaben stehen zusätzlich in ihren bisherigen Spalten.'**
  String get columnFilterNote;

  /// No description provided for @editNamed.
  ///
  /// In de, this message translates to:
  /// **'„{name}“ bearbeiten'**
  String editNamed(String name);

  /// No description provided for @columnsCategories.
  ///
  /// In de, this message translates to:
  /// **'Kategorien als eigene Spalte'**
  String get columnsCategories;

  /// No description provided for @close.
  ///
  /// In de, this message translates to:
  /// **'Schließen'**
  String get close;

  /// No description provided for @columnsAllHidden.
  ///
  /// In de, this message translates to:
  /// **'Alle Spalten sind ausgeblendet. Unter ⋮ → Spalten lassen sie sich wieder einschalten.'**
  String get columnsAllHidden;

  /// No description provided for @columnsDragHint.
  ///
  /// In de, this message translates to:
  /// **'Reihenfolge ändern: die Überschrift einer Spalte kurz gedrückt halten und an die gewünschte Stelle ziehen.'**
  String get columnsDragHint;

  /// No description provided for @moveLeft.
  ///
  /// In de, this message translates to:
  /// **'Nach links verschieben'**
  String get moveLeft;

  /// No description provided for @moveRight.
  ///
  /// In de, this message translates to:
  /// **'Nach rechts verschieben'**
  String get moveRight;

  /// No description provided for @columnsNarrowHint.
  ///
  /// In de, this message translates to:
  /// **'In einem schmalen Fenster passen weniger Spalten nebeneinander als eingestellt.'**
  String get columnsNarrowHint;

  /// No description provided for @columnsDragHintTouch.
  ///
  /// In de, this message translates to:
  /// **'Reihenfolge ändern: auf eine Überschrift lange drücken und sie an die gewünschte Stelle ziehen.'**
  String get columnsDragHintTouch;

  /// No description provided for @moveUp.
  ///
  /// In de, this message translates to:
  /// **'Nach oben verschieben'**
  String get moveUp;

  /// No description provided for @moveDown.
  ///
  /// In de, this message translates to:
  /// **'Nach unten verschieben'**
  String get moveDown;

  /// No description provided for @sort.
  ///
  /// In de, this message translates to:
  /// **'Sortieren'**
  String get sort;

  /// No description provided for @sortByDate.
  ///
  /// In de, this message translates to:
  /// **'Nach Datum'**
  String get sortByDate;

  /// No description provided for @sortByCategory.
  ///
  /// In de, this message translates to:
  /// **'Nach Kategorie'**
  String get sortByCategory;

  /// No description provided for @sortByName.
  ///
  /// In de, this message translates to:
  /// **'Nach Name (A–Z)'**
  String get sortByName;

  /// No description provided for @filterByCategory.
  ///
  /// In de, this message translates to:
  /// **'Nach Kategorie filtern'**
  String get filterByCategory;

  /// No description provided for @showCompleted.
  ///
  /// In de, this message translates to:
  /// **'Erledigte anzeigen'**
  String get showCompleted;

  /// No description provided for @hideCompleted.
  ///
  /// In de, this message translates to:
  /// **'Erledigte ausblenden'**
  String get hideCompleted;

  /// No description provided for @completedHidden.
  ///
  /// In de, this message translates to:
  /// **'Erledigte ausgeblendet'**
  String get completedHidden;

  /// No description provided for @completedShown.
  ///
  /// In de, this message translates to:
  /// **'Erledigte werden angezeigt'**
  String get completedShown;

  /// No description provided for @deleteCompleted.
  ///
  /// In de, this message translates to:
  /// **'Erledigte löschen'**
  String get deleteCompleted;

  /// No description provided for @noCompleted.
  ///
  /// In de, this message translates to:
  /// **'Keine erledigten Aufgaben'**
  String get noCompleted;

  /// No description provided for @completedDeleted.
  ///
  /// In de, this message translates to:
  /// **'{count} erledigte gelöscht'**
  String completedDeleted(int count);

  /// No description provided for @completedTasks.
  ///
  /// In de, this message translates to:
  /// **'Erledigte Aufgaben'**
  String get completedTasks;

  /// No description provided for @subtask.
  ///
  /// In de, this message translates to:
  /// **'Unteraufgabe'**
  String get subtask;

  /// No description provided for @subtasks.
  ///
  /// In de, this message translates to:
  /// **'Unteraufgaben'**
  String get subtasks;

  /// No description provided for @removeSubtask.
  ///
  /// In de, this message translates to:
  /// **'Unteraufgabe entfernen'**
  String get removeSubtask;

  /// No description provided for @notes.
  ///
  /// In de, this message translates to:
  /// **'Notiz'**
  String get notes;

  /// No description provided for @notesHint.
  ///
  /// In de, this message translates to:
  /// **'Mehr zur Aufgabe …'**
  String get notesHint;

  /// No description provided for @schemaOutdated.
  ///
  /// In de, this message translates to:
  /// **'Die Datenbank ist älter als die App: In Supabase die Datei schema.sql noch einmal ausführen.'**
  String get schemaOutdated;

  /// No description provided for @dueOn.
  ///
  /// In de, this message translates to:
  /// **'Fällig am'**
  String get dueOn;

  /// No description provided for @dateAndTime.
  ///
  /// In de, this message translates to:
  /// **'Datum und Uhrzeit'**
  String get dateAndTime;

  /// No description provided for @time.
  ///
  /// In de, this message translates to:
  /// **'Uhrzeit'**
  String get time;

  /// No description provided for @hour.
  ///
  /// In de, this message translates to:
  /// **'Stunde'**
  String get hour;

  /// No description provided for @minute.
  ///
  /// In de, this message translates to:
  /// **'Minute'**
  String get minute;

  /// No description provided for @quickDate.
  ///
  /// In de, this message translates to:
  /// **'Schnellauswahl Datum'**
  String get quickDate;

  /// No description provided for @quickTime.
  ///
  /// In de, this message translates to:
  /// **'Schnellauswahl Uhrzeit'**
  String get quickTime;

  /// No description provided for @inOneWeek.
  ///
  /// In de, this message translates to:
  /// **'In 1 Woche'**
  String get inOneWeek;

  /// No description provided for @prevMonth.
  ///
  /// In de, this message translates to:
  /// **'Voriger Monat'**
  String get prevMonth;

  /// No description provided for @prevLists.
  ///
  /// In de, this message translates to:
  /// **'Vorherige Listen'**
  String get prevLists;

  /// No description provided for @nextLists.
  ///
  /// In de, this message translates to:
  /// **'Nächste Listen'**
  String get nextLists;

  /// No description provided for @todayAllDone.
  ///
  /// In de, this message translates to:
  /// **'Alles erledigt'**
  String get todayAllDone;

  /// No description provided for @todayOpen.
  ///
  /// In de, this message translates to:
  /// **'{count} offen'**
  String todayOpen(int count);

  /// No description provided for @todayOpenLate.
  ///
  /// In de, this message translates to:
  /// **'{count} offen, davon {late} überfällig'**
  String todayOpenLate(int count, int late);

  /// No description provided for @nextMonth.
  ///
  /// In de, this message translates to:
  /// **'Nächster Monat'**
  String get nextMonth;

  /// No description provided for @a11yDone.
  ///
  /// In de, this message translates to:
  /// **'Erledigt: {title}'**
  String a11yDone(String title);

  /// No description provided for @a11yReopen.
  ///
  /// In de, this message translates to:
  /// **'Wieder öffnen: {title}'**
  String a11yReopen(String title);

  /// No description provided for @a11yCheckSub.
  ///
  /// In de, this message translates to:
  /// **'Unteraufgabe abhaken: {title}'**
  String a11yCheckSub(String title);

  /// No description provided for @a11yReopenSub.
  ///
  /// In de, this message translates to:
  /// **'Unteraufgabe wieder öffnen: {title}'**
  String a11yReopenSub(String title);

  /// No description provided for @categoryLabel.
  ///
  /// In de, this message translates to:
  /// **'Kategorie: {name}'**
  String categoryLabel(String name);

  /// No description provided for @deletedItem.
  ///
  /// In de, this message translates to:
  /// **'„{name}“ gelöscht'**
  String deletedItem(String name);

  /// No description provided for @deletedCatMoved.
  ///
  /// In de, this message translates to:
  /// **'„{name}“ gelöscht, Aufgaben → {target}'**
  String deletedCatMoved(String name, String target);

  /// No description provided for @infoDue.
  ///
  /// In de, this message translates to:
  /// **'Fällig {day}'**
  String infoDue(String day);

  /// No description provided for @infoHandIn.
  ///
  /// In de, this message translates to:
  /// **'Abgabe {day}'**
  String infoHandIn(String day);

  /// No description provided for @infoListFrom.
  ///
  /// In de, this message translates to:
  /// **'{info} · in der Liste ab {day}'**
  String infoListFrom(String info, String day);

  /// No description provided for @dayWithTime.
  ///
  /// In de, this message translates to:
  /// **'{day}, {time}'**
  String dayWithTime(String day, String time);

  /// No description provided for @weekdayWithDate.
  ///
  /// In de, this message translates to:
  /// **'{weekday}, {date}'**
  String weekdayWithDate(String weekday, String date);

  /// No description provided for @weekdayShortWithDate.
  ///
  /// In de, this message translates to:
  /// **'{weekday} {date}'**
  String weekdayShortWithDate(String weekday, String date);

  /// No description provided for @progress.
  ///
  /// In de, this message translates to:
  /// **'{done}/{total}'**
  String progress(int done, int total);

  /// No description provided for @pendingSyncHint.
  ///
  /// In de, this message translates to:
  /// **'Wird synchronisiert, sobald du online bist'**
  String get pendingSyncHint;

  /// No description provided for @habits.
  ///
  /// In de, this message translates to:
  /// **'Gewohnheiten'**
  String get habits;

  /// No description provided for @habit.
  ///
  /// In de, this message translates to:
  /// **'Gewohnheit'**
  String get habit;

  /// No description provided for @newHabit.
  ///
  /// In de, this message translates to:
  /// **'Neue Gewohnheit'**
  String get newHabit;

  /// No description provided for @editHabit.
  ///
  /// In de, this message translates to:
  /// **'Gewohnheit bearbeiten'**
  String get editHabit;

  /// No description provided for @daily.
  ///
  /// In de, this message translates to:
  /// **'Täglich'**
  String get daily;

  /// No description provided for @habitsCheckAll.
  ///
  /// In de, this message translates to:
  /// **'Alle Gewohnheiten für heute abhaken'**
  String get habitsCheckAll;

  /// No description provided for @habitsReopenAll.
  ///
  /// In de, this message translates to:
  /// **'Alle Gewohnheiten wieder öffnen'**
  String get habitsReopenAll;

  /// No description provided for @habitHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. Wasser trinken'**
  String get habitHint;

  /// No description provided for @a11yHabitDoneToday.
  ///
  /// In de, this message translates to:
  /// **'{name} heute erledigt'**
  String a11yHabitDoneToday(String name);

  /// No description provided for @a11yHabitReopen.
  ///
  /// In de, this message translates to:
  /// **'{name} wieder öffnen'**
  String a11yHabitReopen(String name);

  /// No description provided for @a11yHabitDay.
  ///
  /// In de, this message translates to:
  /// **'{name}, {date}'**
  String a11yHabitDay(String name, String date);

  /// No description provided for @noHabits.
  ///
  /// In de, this message translates to:
  /// **'Noch keine Gewohnheiten – tippe auf +.'**
  String get noHabits;

  /// No description provided for @streakDays.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Tag} other{{count} Tage}}'**
  String streakDays(int count);

  /// No description provided for @categories.
  ///
  /// In de, this message translates to:
  /// **'Kategorien'**
  String get categories;

  /// No description provided for @manageCategories.
  ///
  /// In de, this message translates to:
  /// **'Kategorien verwalten'**
  String get manageCategories;

  /// No description provided for @newCategory.
  ///
  /// In de, this message translates to:
  /// **'Neue Kategorie'**
  String get newCategory;

  /// No description provided for @editCategory.
  ///
  /// In de, this message translates to:
  /// **'Kategorie bearbeiten'**
  String get editCategory;

  /// No description provided for @errCategoryExists.
  ///
  /// In de, this message translates to:
  /// **'Diese Kategorie gibt es schon.'**
  String get errCategoryExists;

  /// No description provided for @errName.
  ///
  /// In de, this message translates to:
  /// **'Bitte gib einen Namen ein.'**
  String get errName;

  /// No description provided for @categoryHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. Referat'**
  String get categoryHint;

  /// No description provided for @catHomework.
  ///
  /// In de, this message translates to:
  /// **'Hausübung'**
  String get catHomework;

  /// No description provided for @catTask.
  ///
  /// In de, this message translates to:
  /// **'Aufgabe'**
  String get catTask;

  /// No description provided for @catTest.
  ///
  /// In de, this message translates to:
  /// **'Test'**
  String get catTest;

  /// No description provided for @catAppointment.
  ///
  /// In de, this message translates to:
  /// **'Termin'**
  String get catAppointment;

  /// No description provided for @doWhen.
  ///
  /// In de, this message translates to:
  /// **'Erledigen'**
  String get doWhen;

  /// No description provided for @showInTasks.
  ///
  /// In de, this message translates to:
  /// **'In Aufgaben zeigen'**
  String get showInTasks;

  /// No description provided for @listFromAlways.
  ///
  /// In de, this message translates to:
  /// **'Immer'**
  String get listFromAlways;

  /// No description provided for @listFromWeek.
  ///
  /// In de, this message translates to:
  /// **'Ab „Diese Woche“'**
  String get listFromWeek;

  /// No description provided for @listFromTomorrow.
  ///
  /// In de, this message translates to:
  /// **'Ab „Morgen“'**
  String get listFromTomorrow;

  /// No description provided for @listFromToday.
  ///
  /// In de, this message translates to:
  /// **'Ab „Heute“'**
  String get listFromToday;

  /// No description provided for @listFromNever.
  ///
  /// In de, this message translates to:
  /// **'Nie'**
  String get listFromNever;

  /// No description provided for @hiddenByCategory.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Aufgabe ausgeblendet} other{{count} Aufgaben ausgeblendet}} – einstellbar bei der Kategorie'**
  String hiddenByCategory(int count);

  /// No description provided for @offsetSameDay.
  ///
  /// In de, this message translates to:
  /// **'Selber Tag'**
  String get offsetSameDay;

  /// No description provided for @offsetDaysBefore.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Tag vorher} other{{count} Tage vorher}}'**
  String offsetDaysBefore(int count);

  /// No description provided for @offsetWeekBefore.
  ///
  /// In de, this message translates to:
  /// **'1 Woche vorher'**
  String get offsetWeekBefore;

  /// No description provided for @catDoSameDay.
  ///
  /// In de, this message translates to:
  /// **'Am selben Tag erledigen · {open} offen'**
  String catDoSameDay(int open);

  /// No description provided for @catDoDaysBefore.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Tag vorher erledigen · {open} offen} other{{count} Tage vorher erledigen · {open} offen}}'**
  String catDoDaysBefore(int count, int open);

  /// No description provided for @catDoWeekBefore.
  ///
  /// In de, this message translates to:
  /// **'1 Woche vorher erledigen · {open} offen'**
  String catDoWeekBefore(int open);

  /// No description provided for @categoriesCount.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Kategorie} other{{count} Kategorien}}'**
  String categoriesCount(int count);

  /// No description provided for @newBlock.
  ///
  /// In de, this message translates to:
  /// **'Neuer Block'**
  String get newBlock;

  /// No description provided for @editBlock.
  ///
  /// In de, this message translates to:
  /// **'Block bearbeiten'**
  String get editBlock;

  /// No description provided for @blockView.
  ///
  /// In de, this message translates to:
  /// **'Block'**
  String get blockView;

  /// No description provided for @edit.
  ///
  /// In de, this message translates to:
  /// **'Bearbeiten'**
  String get edit;

  /// No description provided for @blockOnlyWeek.
  ///
  /// In de, this message translates to:
  /// **'Nur in der Woche {range}'**
  String blockOnlyWeek(String range);

  /// No description provided for @blockTask.
  ///
  /// In de, this message translates to:
  /// **'Aufgabe dazu'**
  String get blockTask;

  /// No description provided for @blockTaskGone.
  ///
  /// In de, this message translates to:
  /// **'Die Aufgabe dazu gibt es nicht mehr.'**
  String get blockTaskGone;

  /// No description provided for @blockGone.
  ///
  /// In de, this message translates to:
  /// **'Diesen Block gibt es nicht mehr.'**
  String get blockGone;

  /// No description provided for @blockAdded.
  ///
  /// In de, this message translates to:
  /// **'Block angelegt'**
  String get blockAdded;

  /// No description provided for @blocksAdded.
  ///
  /// In de, this message translates to:
  /// **'{count} Blöcke angelegt'**
  String blocksAdded(int count);

  /// No description provided for @blockDeleted.
  ///
  /// In de, this message translates to:
  /// **'Block gelöscht'**
  String get blockDeleted;

  /// No description provided for @from.
  ///
  /// In de, this message translates to:
  /// **'Von'**
  String get from;

  /// No description provided for @to.
  ///
  /// In de, this message translates to:
  /// **'Bis'**
  String get to;

  /// No description provided for @timeWithDuration.
  ///
  /// In de, this message translates to:
  /// **'Zeit · {duration}'**
  String timeWithDuration(String duration);

  /// No description provided for @day.
  ///
  /// In de, this message translates to:
  /// **'Tag'**
  String get day;

  /// No description provided for @days.
  ///
  /// In de, this message translates to:
  /// **'Tage'**
  String get days;

  /// No description provided for @everyWeek.
  ///
  /// In de, this message translates to:
  /// **'Jede Woche'**
  String get everyWeek;

  /// No description provided for @repeatEveryWeek.
  ///
  /// In de, this message translates to:
  /// **'Jede Woche wiederholen'**
  String get repeatEveryWeek;

  /// No description provided for @errToAfterFrom.
  ///
  /// In de, this message translates to:
  /// **'„Bis“ muss nach „Von“ liegen.'**
  String get errToAfterFrom;

  /// No description provided for @durInvalid.
  ///
  /// In de, this message translates to:
  /// **'„Bis“ muss nach „Von“ liegen'**
  String get durInvalid;

  /// No description provided for @errPickDay.
  ///
  /// In de, this message translates to:
  /// **'Bitte wähle mindestens einen Tag.'**
  String get errPickDay;

  /// No description provided for @tasksThatDay.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben an diesem Tag'**
  String get tasksThatDay;

  /// No description provided for @blockHint.
  ///
  /// In de, this message translates to:
  /// **'Schule, Training …'**
  String get blockHint;

  /// No description provided for @prevWeek.
  ///
  /// In de, this message translates to:
  /// **'Vorige Woche'**
  String get prevWeek;

  /// No description provided for @nextWeek.
  ///
  /// In de, this message translates to:
  /// **'Nächste Woche'**
  String get nextWeek;

  /// No description provided for @prevDay.
  ///
  /// In de, this message translates to:
  /// **'Voriger Tag'**
  String get prevDay;

  /// No description provided for @nextDay.
  ///
  /// In de, this message translates to:
  /// **'Nächster Tag'**
  String get nextDay;

  /// No description provided for @backToWeek.
  ///
  /// In de, this message translates to:
  /// **'Zurück zur Woche'**
  String get backToWeek;

  /// No description provided for @showDay.
  ///
  /// In de, this message translates to:
  /// **'{day} anzeigen'**
  String showDay(String day);

  /// No description provided for @weekNumber.
  ///
  /// In de, this message translates to:
  /// **'KW {number}'**
  String weekNumber(int number);

  /// No description provided for @dayAndWeek.
  ///
  /// In de, this message translates to:
  /// **'{day} · {week}'**
  String dayAndWeek(String day, String week);

  /// No description provided for @rangeDash.
  ///
  /// In de, this message translates to:
  /// **'{from} – {to}'**
  String rangeDash(String from, String to);

  /// No description provided for @a11yBlock.
  ///
  /// In de, this message translates to:
  /// **'{name}, {day} {from} bis {to}'**
  String a11yBlock(String name, String day, String from, String to);

  /// No description provided for @durHoursMin.
  ///
  /// In de, this message translates to:
  /// **'{hours} Std. {minutes} Min.'**
  String durHoursMin(int hours, int minutes);

  /// No description provided for @durHours.
  ///
  /// In de, this message translates to:
  /// **'{hours} Std.'**
  String durHours(int hours);

  /// No description provided for @durMin.
  ///
  /// In de, this message translates to:
  /// **'{minutes} Min.'**
  String durMin(int minutes);

  /// No description provided for @quickPlus30.
  ///
  /// In de, this message translates to:
  /// **'+30 Min.'**
  String get quickPlus30;

  /// No description provided for @quickPlus60.
  ///
  /// In de, this message translates to:
  /// **'+1 Std.'**
  String get quickPlus60;

  /// No description provided for @quickPlus90.
  ///
  /// In de, this message translates to:
  /// **'+1½ Std.'**
  String get quickPlus90;

  /// No description provided for @quickPlus120.
  ///
  /// In de, this message translates to:
  /// **'+2 Std.'**
  String get quickPlus120;

  /// No description provided for @activity.
  ///
  /// In de, this message translates to:
  /// **'Aktivität'**
  String get activity;

  /// No description provided for @period.
  ///
  /// In de, this message translates to:
  /// **'Zeitraum'**
  String get period;

  /// No description provided for @less.
  ///
  /// In de, this message translates to:
  /// **'weniger'**
  String get less;

  /// No description provided for @more.
  ///
  /// In de, this message translates to:
  /// **'mehr'**
  String get more;

  /// No description provided for @perDay.
  ///
  /// In de, this message translates to:
  /// **'pro Tag'**
  String get perDay;

  /// No description provided for @tileDone.
  ///
  /// In de, this message translates to:
  /// **'erledigt'**
  String get tileDone;

  /// No description provided for @tileStreak.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{Tag Serie} other{Tage Serie}}'**
  String tileStreak(int count);

  /// No description provided for @daysRange.
  ///
  /// In de, this message translates to:
  /// **'{count} Tage'**
  String daysRange(int count);

  /// No description provided for @heatSummary.
  ///
  /// In de, this message translates to:
  /// **'<b>{total}</b> erledigt an <b>{days}</b> Tagen'**
  String heatSummary(int total, int days);

  /// No description provided for @heatDay.
  ///
  /// In de, this message translates to:
  /// **'{date}: <b>{count}</b> erledigt'**
  String heatDay(String date, int count);

  /// No description provided for @a11yHeatDay.
  ///
  /// In de, this message translates to:
  /// **'{date}: {count} erledigt'**
  String a11yHeatDay(String date, int count);

  /// No description provided for @chartA11y.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 erledigte Aufgabe} other{{count} erledigte Aufgaben}} in {days} Tagen'**
  String chartA11y(int count, int days);

  /// No description provided for @barTooltip.
  ///
  /// In de, this message translates to:
  /// **'{day}: {count}'**
  String barTooltip(String day, int count);

  /// No description provided for @byCategory.
  ///
  /// In de, this message translates to:
  /// **'Nach Kategorie'**
  String get byCategory;

  /// No description provided for @language.
  ///
  /// In de, this message translates to:
  /// **'Sprache'**
  String get language;

  /// No description provided for @appearance.
  ///
  /// In de, this message translates to:
  /// **'Darstellung'**
  String get appearance;

  /// No description provided for @light.
  ///
  /// In de, this message translates to:
  /// **'Hell'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In de, this message translates to:
  /// **'Dunkel'**
  String get dark;

  /// No description provided for @system.
  ///
  /// In de, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @theme.
  ///
  /// In de, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @themeHimmel.
  ///
  /// In de, this message translates to:
  /// **'Himmel'**
  String get themeHimmel;

  /// No description provided for @themeOzean.
  ///
  /// In de, this message translates to:
  /// **'Ozean'**
  String get themeOzean;

  /// No description provided for @themeMint.
  ///
  /// In de, this message translates to:
  /// **'Mint'**
  String get themeMint;

  /// No description provided for @themeWald.
  ///
  /// In de, this message translates to:
  /// **'Wald'**
  String get themeWald;

  /// No description provided for @themeSonne.
  ///
  /// In de, this message translates to:
  /// **'Sonne'**
  String get themeSonne;

  /// No description provided for @themeAbendrot.
  ///
  /// In de, this message translates to:
  /// **'Abendrot'**
  String get themeAbendrot;

  /// No description provided for @themeBeere.
  ///
  /// In de, this message translates to:
  /// **'Beere'**
  String get themeBeere;

  /// No description provided for @themeLavendel.
  ///
  /// In de, this message translates to:
  /// **'Lavendel'**
  String get themeLavendel;

  /// No description provided for @themeNord.
  ///
  /// In de, this message translates to:
  /// **'Nord'**
  String get themeNord;

  /// No description provided for @themeGraphit.
  ///
  /// In de, this message translates to:
  /// **'Graphit'**
  String get themeGraphit;

  /// No description provided for @colorSkyBlue.
  ///
  /// In de, this message translates to:
  /// **'Himmelblau'**
  String get colorSkyBlue;

  /// No description provided for @colorMintGreen.
  ///
  /// In de, this message translates to:
  /// **'Mintgrün'**
  String get colorMintGreen;

  /// No description provided for @colorSunYellow.
  ///
  /// In de, this message translates to:
  /// **'Sonnengelb'**
  String get colorSunYellow;

  /// No description provided for @colorCoral.
  ///
  /// In de, this message translates to:
  /// **'Koralle'**
  String get colorCoral;

  /// No description provided for @colorLavender.
  ///
  /// In de, this message translates to:
  /// **'Lavendel'**
  String get colorLavender;

  /// No description provided for @reminders.
  ///
  /// In de, this message translates to:
  /// **'Erinnerungen'**
  String get reminders;

  /// No description provided for @grid.
  ///
  /// In de, this message translates to:
  /// **'Raster (Minuten)'**
  String get grid;

  /// No description provided for @weekStartsOn.
  ///
  /// In de, this message translates to:
  /// **'Woche beginnt am'**
  String get weekStartsOn;

  /// No description provided for @dayStarts.
  ///
  /// In de, this message translates to:
  /// **'Tag beginnt'**
  String get dayStarts;

  /// No description provided for @dayEnds.
  ///
  /// In de, this message translates to:
  /// **'Tag endet'**
  String get dayEnds;

  /// No description provided for @storage.
  ///
  /// In de, this message translates to:
  /// **'Speicherort'**
  String get storage;

  /// No description provided for @database.
  ///
  /// In de, this message translates to:
  /// **'Datenbank'**
  String get database;

  /// No description provided for @signOut.
  ///
  /// In de, this message translates to:
  /// **'Abmelden'**
  String get signOut;

  /// No description provided for @offline.
  ///
  /// In de, this message translates to:
  /// **'Offline'**
  String get offline;

  /// No description provided for @offlinePending.
  ///
  /// In de, this message translates to:
  /// **'Offline · {count} warten'**
  String offlinePending(int count);

  /// No description provided for @synced.
  ///
  /// In de, this message translates to:
  /// **'Synchronisiert'**
  String get synced;

  /// No description provided for @syncing.
  ///
  /// In de, this message translates to:
  /// **'Synchronisiere …'**
  String get syncing;

  /// No description provided for @allSynced.
  ///
  /// In de, this message translates to:
  /// **'Alles synchronisiert'**
  String get allSynced;

  /// No description provided for @offlineToast.
  ///
  /// In de, this message translates to:
  /// **'Offline – Änderungen werden am Gerät gespeichert'**
  String get offlineToast;

  /// No description provided for @backOnline.
  ///
  /// In de, this message translates to:
  /// **'Wieder online'**
  String get backOnline;

  /// No description provided for @backOnlineSyncing.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{Wieder online – synchronisiere 1 Änderung …} other{Wieder online – synchronisiere {count} Änderungen …}}'**
  String backOnlineSyncing(int count);

  /// No description provided for @savedOnDevice.
  ///
  /// In de, this message translates to:
  /// **'Am Gerät gespeichert'**
  String get savedOnDevice;

  /// No description provided for @savedOnDeviceLater.
  ///
  /// In de, this message translates to:
  /// **'Am Gerät gespeichert – wird später synchronisiert'**
  String get savedOnDeviceLater;

  /// No description provided for @noSyncOtherDevices.
  ///
  /// In de, this message translates to:
  /// **'Kein Abgleich mit anderen Geräten'**
  String get noSyncOtherDevices;

  /// No description provided for @connectToDb.
  ///
  /// In de, this message translates to:
  /// **'Mit Datenbank verbinden'**
  String get connectToDb;

  /// No description provided for @connectToDbSub.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben auf Handy und PC abgleichen'**
  String get connectToDbSub;

  /// No description provided for @notifChannelName.
  ///
  /// In de, this message translates to:
  /// **'Erinnerungen'**
  String get notifChannelName;

  /// No description provided for @notification.
  ///
  /// In de, this message translates to:
  /// **'Benachrichtigung'**
  String get notification;

  /// No description provided for @remindNone.
  ///
  /// In de, this message translates to:
  /// **'Keine'**
  String get remindNone;

  /// No description provided for @remindAtTime.
  ///
  /// In de, this message translates to:
  /// **'Zum Zeitpunkt'**
  String get remindAtTime;

  /// No description provided for @remindBefore.
  ///
  /// In de, this message translates to:
  /// **'{duration} vorher'**
  String remindBefore(String duration);

  /// No description provided for @remindCustom.
  ///
  /// In de, this message translates to:
  /// **'Eigene Zeit …'**
  String get remindCustom;

  /// No description provided for @remindMinutes.
  ///
  /// In de, this message translates to:
  /// **'Minuten vorher'**
  String get remindMinutes;

  /// No description provided for @remindNeedsTime.
  ///
  /// In de, this message translates to:
  /// **'Nur mit Uhrzeit'**
  String get remindNeedsTime;

  /// No description provided for @remindOff.
  ///
  /// In de, this message translates to:
  /// **'In den Optionen ausgeschaltet'**
  String get remindOff;

  /// No description provided for @exactRemind.
  ///
  /// In de, this message translates to:
  /// **'Pünktliche Benachrichtigungen'**
  String get exactRemind;

  /// No description provided for @exactRemindSub.
  ///
  /// In de, this message translates to:
  /// **'Freiwillig. Ohne Erlaubnis kommen sie auch, aber manchmal etwas später.'**
  String get exactRemindSub;

  /// No description provided for @errRemindMinutes.
  ///
  /// In de, this message translates to:
  /// **'Bitte 1 bis 10080 Minuten eingeben (höchstens 7 Tage).'**
  String get errRemindMinutes;

  /// No description provided for @notifChannelDesc.
  ///
  /// In de, this message translates to:
  /// **'Erinnert an Aufgaben mit Uhrzeit und an Blöcke'**
  String get notifChannelDesc;

  /// No description provided for @yearly.
  ///
  /// In de, this message translates to:
  /// **'Jährlich'**
  String get yearly;

  /// No description provided for @yearlyHint.
  ///
  /// In de, this message translates to:
  /// **'Wiederholt sich jedes Jahr'**
  String get yearlyHint;

  /// No description provided for @doneYearly.
  ///
  /// In de, this message translates to:
  /// **'Erledigt – nächstes Jahr wieder'**
  String get doneYearly;

  /// No description provided for @repeat.
  ///
  /// In de, this message translates to:
  /// **'Wiederholen'**
  String get repeat;

  /// No description provided for @repeatNever.
  ///
  /// In de, this message translates to:
  /// **'Nie'**
  String get repeatNever;

  /// No description provided for @weekly.
  ///
  /// In de, this message translates to:
  /// **'Wöchentlich'**
  String get weekly;

  /// No description provided for @monthly.
  ///
  /// In de, this message translates to:
  /// **'Monatlich'**
  String get monthly;

  /// No description provided for @dailyHint.
  ///
  /// In de, this message translates to:
  /// **'Wiederholt sich jeden Tag'**
  String get dailyHint;

  /// No description provided for @weeklyHint.
  ///
  /// In de, this message translates to:
  /// **'Wiederholt sich jede Woche'**
  String get weeklyHint;

  /// No description provided for @monthlyHint.
  ///
  /// In de, this message translates to:
  /// **'Wiederholt sich jeden Monat'**
  String get monthlyHint;

  /// No description provided for @doneRepeat.
  ///
  /// In de, this message translates to:
  /// **'Erledigt – kommt wieder'**
  String get doneRepeat;

  /// No description provided for @holidayLine.
  ///
  /// In de, this message translates to:
  /// **'Feiertag: {name}'**
  String holidayLine(String name);

  /// No description provided for @hNewYear.
  ///
  /// In de, this message translates to:
  /// **'Neujahr'**
  String get hNewYear;

  /// No description provided for @hEpiphany.
  ///
  /// In de, this message translates to:
  /// **'Heilige Drei Könige'**
  String get hEpiphany;

  /// No description provided for @hEasterMonday.
  ///
  /// In de, this message translates to:
  /// **'Ostermontag'**
  String get hEasterMonday;

  /// No description provided for @hLabourDay.
  ///
  /// In de, this message translates to:
  /// **'Staatsfeiertag'**
  String get hLabourDay;

  /// No description provided for @hAscension.
  ///
  /// In de, this message translates to:
  /// **'Christi Himmelfahrt'**
  String get hAscension;

  /// No description provided for @hWhitMonday.
  ///
  /// In de, this message translates to:
  /// **'Pfingstmontag'**
  String get hWhitMonday;

  /// No description provided for @hCorpusChristi.
  ///
  /// In de, this message translates to:
  /// **'Fronleichnam'**
  String get hCorpusChristi;

  /// No description provided for @hAssumption.
  ///
  /// In de, this message translates to:
  /// **'Mariä Himmelfahrt'**
  String get hAssumption;

  /// No description provided for @hNationalDay.
  ///
  /// In de, this message translates to:
  /// **'Nationalfeiertag'**
  String get hNationalDay;

  /// No description provided for @hAllSaints.
  ///
  /// In de, this message translates to:
  /// **'Allerheiligen'**
  String get hAllSaints;

  /// No description provided for @hImmaculate.
  ///
  /// In de, this message translates to:
  /// **'Mariä Empfängnis'**
  String get hImmaculate;

  /// No description provided for @hChristmas.
  ///
  /// In de, this message translates to:
  /// **'Christtag'**
  String get hChristmas;

  /// No description provided for @hStStephen.
  ///
  /// In de, this message translates to:
  /// **'Stefanitag'**
  String get hStStephen;

  /// No description provided for @yes.
  ///
  /// In de, this message translates to:
  /// **'Ja'**
  String get yes;

  /// No description provided for @no.
  ///
  /// In de, this message translates to:
  /// **'Nein'**
  String get no;

  /// No description provided for @exportData.
  ///
  /// In de, this message translates to:
  /// **'Daten exportieren'**
  String get exportData;

  /// No description provided for @exportSub.
  ///
  /// In de, this message translates to:
  /// **'Als PDF, Text oder Tabelle speichern'**
  String get exportSub;

  /// No description provided for @exportPdfSub.
  ///
  /// In de, this message translates to:
  /// **'Zum Lesen und Drucken'**
  String get exportPdfSub;

  /// No description provided for @exportTxtSub.
  ///
  /// In de, this message translates to:
  /// **'Einfacher Text'**
  String get exportTxtSub;

  /// No description provided for @exportCsvSub.
  ///
  /// In de, this message translates to:
  /// **'Tabelle für Excel'**
  String get exportCsvSub;

  /// No description provided for @exportSaved.
  ///
  /// In de, this message translates to:
  /// **'Export gespeichert'**
  String get exportSaved;

  /// No description provided for @exportFailed.
  ///
  /// In de, this message translates to:
  /// **'Export fehlgeschlagen'**
  String get exportFailed;

  /// No description provided for @colTitle.
  ///
  /// In de, this message translates to:
  /// **'Titel'**
  String get colTitle;

  /// No description provided for @colCategory.
  ///
  /// In de, this message translates to:
  /// **'Kategorie'**
  String get colCategory;

  /// No description provided for @colDue.
  ///
  /// In de, this message translates to:
  /// **'Abgabe'**
  String get colDue;

  /// No description provided for @colDaysDone.
  ///
  /// In de, this message translates to:
  /// **'Tage erledigt'**
  String get colDaysDone;

  /// No description provided for @colLastDone.
  ///
  /// In de, this message translates to:
  /// **'Zuletzt erledigt'**
  String get colLastDone;

  /// No description provided for @colDay.
  ///
  /// In de, this message translates to:
  /// **'Tag'**
  String get colDay;

  /// No description provided for @colFrom.
  ///
  /// In de, this message translates to:
  /// **'Von'**
  String get colFrom;

  /// No description provided for @colTo.
  ///
  /// In de, this message translates to:
  /// **'Bis'**
  String get colTo;

  /// No description provided for @colLeadDays.
  ///
  /// In de, this message translates to:
  /// **'Vorlauf (Tage)'**
  String get colLeadDays;

  /// No description provided for @exportStamp.
  ///
  /// In de, this message translates to:
  /// **'Stand: {date}'**
  String exportStamp(String date);

  /// No description provided for @exportWeekOf.
  ///
  /// In de, this message translates to:
  /// **'Nur Woche ab {date}'**
  String exportWeekOf(String date);

  /// No description provided for @updates.
  ///
  /// In de, this message translates to:
  /// **'Updates'**
  String get updates;

  /// No description provided for @updateVersion.
  ///
  /// In de, this message translates to:
  /// **'Version {version}'**
  String updateVersion(String version);

  /// No description provided for @updateCurrent.
  ///
  /// In de, this message translates to:
  /// **'Version {version} – aktuell'**
  String updateCurrent(String version);

  /// No description provided for @updateChecking.
  ///
  /// In de, this message translates to:
  /// **'Suche nach Updates …'**
  String get updateChecking;

  /// No description provided for @updateAvailable.
  ///
  /// In de, this message translates to:
  /// **'Version {version} ist verfügbar'**
  String updateAvailable(String version);

  /// No description provided for @updateInstall.
  ///
  /// In de, this message translates to:
  /// **'Installieren'**
  String get updateInstall;

  /// No description provided for @updateDownloading.
  ///
  /// In de, this message translates to:
  /// **'Lädt herunter … {percent} %'**
  String updateDownloading(int percent);

  /// No description provided for @updateInstalling.
  ///
  /// In de, this message translates to:
  /// **'Wird installiert – die App startet gleich neu'**
  String get updateInstalling;

  /// No description provided for @updateConfirm.
  ///
  /// In de, this message translates to:
  /// **'Bitte im Fenster von Android auf „Aktualisieren“ tippen'**
  String get updateConfirm;

  /// No description provided for @updateFailed.
  ///
  /// In de, this message translates to:
  /// **'Das hat nicht geklappt – hier klicken, um es noch einmal zu versuchen'**
  String get updateFailed;

  /// No description provided for @langDe.
  ///
  /// In de, this message translates to:
  /// **'Deutsch'**
  String get langDe;

  /// No description provided for @langEn.
  ///
  /// In de, this message translates to:
  /// **'English'**
  String get langEn;

  /// No description provided for @langEs.
  ///
  /// In de, this message translates to:
  /// **'Español'**
  String get langEs;

  /// No description provided for @langFr.
  ///
  /// In de, this message translates to:
  /// **'Français'**
  String get langFr;

  /// No description provided for @langIt.
  ///
  /// In de, this message translates to:
  /// **'Italiano'**
  String get langIt;

  /// No description provided for @langNameDe.
  ///
  /// In de, this message translates to:
  /// **'Deutsch'**
  String get langNameDe;

  /// No description provided for @langNameEn.
  ///
  /// In de, this message translates to:
  /// **'Englisch'**
  String get langNameEn;

  /// No description provided for @langNameEs.
  ///
  /// In de, this message translates to:
  /// **'Spanisch'**
  String get langNameEs;

  /// No description provided for @langNameFr.
  ///
  /// In de, this message translates to:
  /// **'Französisch'**
  String get langNameFr;

  /// No description provided for @langNameIt.
  ///
  /// In de, this message translates to:
  /// **'Italienisch'**
  String get langNameIt;

  /// No description provided for @langSameAsDevice.
  ///
  /// In de, this message translates to:
  /// **'Wie das Gerät'**
  String get langSameAsDevice;

  /// No description provided for @finish.
  ///
  /// In de, this message translates to:
  /// **'Fertig'**
  String get finish;

  /// No description provided for @olderDoneLoad.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 ältere erledigte Aufgabe laden} other{{count} ältere erledigte Aufgaben laden}}'**
  String olderDoneLoad(int count);

  /// No description provided for @olderDoneOffline.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 ältere erledigte Aufgabe ist nur online sichtbar} other{{count} ältere erledigte Aufgaben sind nur online sichtbar}}'**
  String olderDoneOffline(int count);

  /// No description provided for @olderDoneFailed.
  ///
  /// In de, this message translates to:
  /// **'Ältere Aufgaben konnten nicht geladen werden'**
  String get olderDoneFailed;

  /// No description provided for @saveFailed.
  ///
  /// In de, this message translates to:
  /// **'Änderung konnte nicht gespeichert werden – die Liste zeigt wieder den gespeicherten Stand'**
  String get saveFailed;

  /// No description provided for @syncFailed.
  ///
  /// In de, this message translates to:
  /// **'Abgleich fehlgeschlagen'**
  String get syncFailed;

  /// No description provided for @syncProblem.
  ///
  /// In de, this message translates to:
  /// **'Nicht alles ist abgeglichen'**
  String get syncProblem;

  /// No description provided for @syncRejected.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Änderung vom Server abgelehnt – sie bleibt am Gerät} other{{count} Änderungen vom Server abgelehnt – sie bleiben am Gerät}}'**
  String syncRejected(int count);

  /// No description provided for @syncErrorCode.
  ///
  /// In de, this message translates to:
  /// **'Code {code}'**
  String syncErrorCode(String code);

  /// No description provided for @rowsSkipped.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 unlesbarer Eintrag übersprungen} other{{count} unlesbare Einträge übersprungen}}'**
  String rowsSkipped(int count);

  /// No description provided for @exportOlderMissing.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{Ohne 1 ältere erledigte Aufgabe – die gibt es nur online} other{Ohne {count} ältere erledigte Aufgaben – die gibt es nur online}}'**
  String exportOlderMissing(int count);

  /// Erste Zeile der Liste in Flick (Windows-Launcher)
  ///
  /// In de, this message translates to:
  /// **'Heute, {date} · {count, plural, =0{nichts offen} =1{1 offen} other{{count} offen}}'**
  String flickHeader(String date, int count);

  /// No description provided for @flickTimed.
  ///
  /// In de, this message translates to:
  /// **'{time} {title}'**
  String flickTimed(String time, String title);

  /// No description provided for @flickOverdue.
  ///
  /// In de, this message translates to:
  /// **'⚠ {title} (überfällig)'**
  String flickOverdue(String title);

  /// No description provided for @flickToday.
  ///
  /// In de, this message translates to:
  /// **'Heutige Aufgaben für Flick'**
  String get flickToday;

  /// No description provided for @flickTodaySub.
  ///
  /// In de, this message translates to:
  /// **'Zeigt sie im Windows-Launcher Flick, wenn man „Aufgaben“ eintippt'**
  String get flickTodaySub;

  /// No description provided for @flickCopy.
  ///
  /// In de, this message translates to:
  /// **'Flick-Shortcuts kopieren'**
  String get flickCopy;

  /// No description provided for @flickCopySub.
  ///
  /// In de, this message translates to:
  /// **'In Flick „flick config“ eintippen und am Ende einfügen'**
  String get flickCopySub;

  /// No description provided for @flickCopied.
  ///
  /// In de, this message translates to:
  /// **'Flick-Shortcuts kopiert'**
  String get flickCopied;

  /// No description provided for @flickAboutAdd.
  ///
  /// In de, this message translates to:
  /// **'Neue Aufgabe im ToDo Planer'**
  String get flickAboutAdd;

  /// No description provided for @flickAboutToday.
  ///
  /// In de, this message translates to:
  /// **'Heutige Aufgaben aus dem ToDo Planer'**
  String get flickAboutToday;

  /// No description provided for @flickAboutTab.
  ///
  /// In de, this message translates to:
  /// **'ToDo Planer in einem Tab öffnen'**
  String get flickAboutTab;

  /// No description provided for @flickGuideTitle.
  ///
  /// In de, this message translates to:
  /// **'Flick einrichten'**
  String get flickGuideTitle;

  /// No description provided for @flickGuideIntro.
  ///
  /// In de, this message translates to:
  /// **'Die Shortcuts sind kopiert. So kommen sie in Flick:'**
  String get flickGuideIntro;

  /// No description provided for @flickStep1.
  ///
  /// In de, this message translates to:
  /// **'Flick öffnen'**
  String get flickStep1;

  /// No description provided for @flickStep1Sub.
  ///
  /// In de, this message translates to:
  /// **'Alt+Leertaste drücken.'**
  String get flickStep1Sub;

  /// No description provided for @flickStep2.
  ///
  /// In de, this message translates to:
  /// **'„flick config“ eintippen'**
  String get flickStep2;

  /// No description provided for @flickStep2Sub.
  ///
  /// In de, this message translates to:
  /// **'Enter drücken – die Datei config.toml öffnet sich im Editor.'**
  String get flickStep2Sub;

  /// No description provided for @flickStep3.
  ///
  /// In de, this message translates to:
  /// **'Ans Ende einfügen'**
  String get flickStep3;

  /// No description provided for @flickStep3Sub.
  ///
  /// In de, this message translates to:
  /// **'Ganz nach unten gehen und Strg+V drücken. Waren die Shortcuts schon einmal drin, den alten Block vorher löschen – sonst gibt es sie doppelt.'**
  String get flickStep3Sub;

  /// No description provided for @flickStep4.
  ///
  /// In de, this message translates to:
  /// **'Speichern'**
  String get flickStep4;

  /// No description provided for @flickStep4Sub.
  ///
  /// In de, this message translates to:
  /// **'Strg+S drücken. Flick übernimmt die Shortcuts sofort.'**
  String get flickStep4Sub;

  /// No description provided for @flickGuideList.
  ///
  /// In de, this message translates to:
  /// **'Liste „Aufgaben“'**
  String get flickGuideList;

  /// No description provided for @flickGuideTry.
  ///
  /// In de, this message translates to:
  /// **'Das kannst du dann eintippen'**
  String get flickGuideTry;

  /// No description provided for @flickCopyAgain.
  ///
  /// In de, this message translates to:
  /// **'Nochmal kopieren'**
  String get flickCopyAgain;

  /// No description provided for @flickHeading.
  ///
  /// In de, this message translates to:
  /// **'Flick'**
  String get flickHeading;

  /// No description provided for @closeHint.
  ///
  /// In de, this message translates to:
  /// **'Hinweis schließen'**
  String get closeHint;

  /// No description provided for @blockMoved.
  ///
  /// In de, this message translates to:
  /// **'Block verschoben auf {time}'**
  String blockMoved(String time);

  /// No description provided for @pickCategory.
  ///
  /// In de, this message translates to:
  /// **'Kategorie'**
  String get pickCategory;

  /// No description provided for @addTasksToDay.
  ///
  /// In de, this message translates to:
  /// **'Weitere Aufgaben für diesen Tag'**
  String get addTasksToDay;

  /// No description provided for @pickTasksTitle.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben für diesen Tag'**
  String get pickTasksTitle;

  /// No description provided for @pickTasksInfo.
  ///
  /// In de, this message translates to:
  /// **'Alle offenen Aufgaben ab diesem Tag. Die gewählten stehen dann im Block zur Auswahl.'**
  String get pickTasksInfo;

  /// No description provided for @pickTasksNone.
  ///
  /// In de, this message translates to:
  /// **'Keine offenen Aufgaben ab diesem Tag.'**
  String get pickTasksNone;

  /// No description provided for @applyCount.
  ///
  /// In de, this message translates to:
  /// **'{count} übernehmen'**
  String applyCount(int count);

  /// Meldung, wenn alle Gewohnheiten des Tages abgehakt sind
  ///
  /// In de, this message translates to:
  /// **'Alle Gewohnheiten für heute erledigt. Stark!'**
  String get allHabitsDone;

  /// Optionen: Seite des Marktplatzes für Themes und Plugins
  ///
  /// In de, this message translates to:
  /// **'Erweiterungen'**
  String get extensions;

  /// No description provided for @extensionsSub.
  ///
  /// In de, this message translates to:
  /// **'Themes und Plugins'**
  String get extensionsSub;

  /// Suchfeld auf der Seite „Erweiterungen“
  ///
  /// In de, this message translates to:
  /// **'Erweiterungen suchen'**
  String get extSearch;

  /// No description provided for @extThemes.
  ///
  /// In de, this message translates to:
  /// **'Themes'**
  String get extThemes;

  /// No description provided for @extPlugins.
  ///
  /// In de, this message translates to:
  /// **'Plugins'**
  String get extPlugins;

  /// Autor und Version eines Eintrags im Marktplatz
  ///
  /// In de, this message translates to:
  /// **'{author} · Version {version}'**
  String extByline(String author, String version);

  /// No description provided for @extStateOn.
  ///
  /// In de, this message translates to:
  /// **'Installiert'**
  String get extStateOn;

  /// No description provided for @extStateOff.
  ///
  /// In de, this message translates to:
  /// **'Installiert, aus'**
  String get extStateOff;

  /// No description provided for @extInstall.
  ///
  /// In de, this message translates to:
  /// **'Installieren'**
  String get extInstall;

  /// No description provided for @extRemove.
  ///
  /// In de, this message translates to:
  /// **'Entfernen'**
  String get extRemove;

  /// Schalter eines installierten Plugins
  ///
  /// In de, this message translates to:
  /// **'Eingeschaltet'**
  String get extEnabled;

  /// Schalter eines installierten Themes
  ///
  /// In de, this message translates to:
  /// **'Theme verwenden'**
  String get extUseTheme;

  /// No description provided for @extAuthor.
  ///
  /// In de, this message translates to:
  /// **'Autor'**
  String get extAuthor;

  /// No description provided for @extVersion.
  ///
  /// In de, this message translates to:
  /// **'Version'**
  String get extVersion;

  /// No description provided for @extNeedsApp.
  ///
  /// In de, this message translates to:
  /// **'Braucht App-Version'**
  String get extNeedsApp;

  /// No description provided for @extPreview.
  ///
  /// In de, this message translates to:
  /// **'Vorschau'**
  String get extPreview;

  /// Bildschirmleser: Vorschau eines Themes in hell bzw. dunkel
  ///
  /// In de, this message translates to:
  /// **'Vorschau {mode}'**
  String extPreviewOf(String mode);

  /// No description provided for @extRights.
  ///
  /// In de, this message translates to:
  /// **'Rechte'**
  String get extRights;

  /// No description provided for @extLinks.
  ///
  /// In de, this message translates to:
  /// **'Links'**
  String get extLinks;

  /// Titel des Dialogs mit den Rechten eines Plugins
  ///
  /// In de, this message translates to:
  /// **'„{name}“ installieren?'**
  String extInstallTitle(String name);

  /// No description provided for @extInstallIntro.
  ///
  /// In de, this message translates to:
  /// **'Dieses Plugin darf:'**
  String get extInstallIntro;

  /// No description provided for @extInstallNote.
  ///
  /// In de, this message translates to:
  /// **'Du kannst es jederzeit ausschalten oder entfernen.'**
  String get extInstallNote;

  /// No description provided for @rightTasksRead.
  ///
  /// In de, this message translates to:
  /// **'Aufgaben lesen'**
  String get rightTasksRead;

  /// No description provided for @rightTasksWrite.
  ///
  /// In de, this message translates to:
  /// **'Datenbank verändern: Aufgaben anlegen und abhaken (wird mit deinen anderen Geräten abgeglichen)'**
  String get rightTasksWrite;

  /// No description provided for @rightFilesOwn.
  ///
  /// In de, this message translates to:
  /// **'Dateien in einem eigenen Ordner anlegen und löschen'**
  String get rightFilesOwn;

  /// No description provided for @extDetails.
  ///
  /// In de, this message translates to:
  /// **'Details'**
  String get extDetails;

  /// No description provided for @dbWhere.
  ///
  /// In de, this message translates to:
  /// **'Wo liegen deine Daten?'**
  String get dbWhere;

  /// No description provided for @dbSupabase.
  ///
  /// In de, this message translates to:
  /// **'Supabase'**
  String get dbSupabase;

  /// No description provided for @dbOwnSql.
  ///
  /// In de, this message translates to:
  /// **'Eigene Datenbank'**
  String get dbOwnSql;

  /// No description provided for @sqlLead.
  ///
  /// In de, this message translates to:
  /// **'Die App verbindet sich direkt mit deiner eigenen Datenbank und legt die Tabellen selbst an. Angemeldet wird mit dem <b>Datenbank-Benutzer</b> – ein Konto mit E-Mail gibt es dabei nicht.'**
  String get sqlLead;

  /// No description provided for @sqlKind.
  ///
  /// In de, this message translates to:
  /// **'Datenbank-System'**
  String get sqlKind;

  /// No description provided for @sqlHost.
  ///
  /// In de, this message translates to:
  /// **'Server (Host)'**
  String get sqlHost;

  /// No description provided for @sqlHostHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. db.example.com'**
  String get sqlHostHint;

  /// No description provided for @sqlPort.
  ///
  /// In de, this message translates to:
  /// **'Port'**
  String get sqlPort;

  /// No description provided for @sqlDatabase.
  ///
  /// In de, this message translates to:
  /// **'Datenbank'**
  String get sqlDatabase;

  /// No description provided for @sqlDatabaseHint.
  ///
  /// In de, this message translates to:
  /// **'z. B. todo'**
  String get sqlDatabaseHint;

  /// No description provided for @sqlUser.
  ///
  /// In de, this message translates to:
  /// **'Benutzer'**
  String get sqlUser;

  /// No description provided for @sqlPassword.
  ///
  /// In de, this message translates to:
  /// **'Passwort'**
  String get sqlPassword;

  /// No description provided for @sqlTls.
  ///
  /// In de, this message translates to:
  /// **'Verschlüsselt verbinden (TLS)'**
  String get sqlTls;

  /// No description provided for @sqlTlsSub.
  ///
  /// In de, this message translates to:
  /// **'Mit Prüfung des Zertifikats'**
  String get sqlTlsSub;

  /// No description provided for @sqlTlsOffWarning.
  ///
  /// In de, this message translates to:
  /// **'Ohne TLS gehen deine Daten und das Passwort unverschlüsselt durchs Netz. Nur in einem eigenen, vertrauenswürdigen Netz abschalten.'**
  String get sqlTlsOffWarning;

  /// No description provided for @sqlPasswordNote.
  ///
  /// In de, this message translates to:
  /// **'Das Passwort wird <b>unverschlüsselt</b> auf diesem Gerät gespeichert. Nimm am besten einen eigenen Datenbank-Benutzer nur für diese App.'**
  String get sqlPasswordNote;

  /// No description provided for @sqlTest.
  ///
  /// In de, this message translates to:
  /// **'Verbindung testen'**
  String get sqlTest;

  /// No description provided for @sqlTesting.
  ///
  /// In de, this message translates to:
  /// **'Teste …'**
  String get sqlTesting;

  /// No description provided for @sqlTestOk.
  ///
  /// In de, this message translates to:
  /// **'Verbindung klappt – die Tabellen sind angelegt.'**
  String get sqlTestOk;

  /// No description provided for @errSqlHost.
  ///
  /// In de, this message translates to:
  /// **'Bitte den Server angeben – nur den Namen oder die IP-Adresse, ohne https://.'**
  String get errSqlHost;

  /// No description provided for @errSqlPort.
  ///
  /// In de, this message translates to:
  /// **'Der Port muss eine Zahl von 1 bis 65535 sein.'**
  String get errSqlPort;

  /// No description provided for @errSqlDatabaseName.
  ///
  /// In de, this message translates to:
  /// **'Bitte den Namen der Datenbank angeben.'**
  String get errSqlDatabaseName;

  /// No description provided for @errSqlUser.
  ///
  /// In de, this message translates to:
  /// **'Bitte den Benutzer angeben.'**
  String get errSqlUser;

  /// No description provided for @errSqlPassword.
  ///
  /// In de, this message translates to:
  /// **'Bitte das Passwort angeben.'**
  String get errSqlPassword;

  /// No description provided for @errSqlLogin.
  ///
  /// In de, this message translates to:
  /// **'Benutzer oder Passwort stimmen nicht.'**
  String get errSqlLogin;

  /// No description provided for @errSqlNoDatabase.
  ///
  /// In de, this message translates to:
  /// **'Diese Datenbank gibt es auf dem Server nicht.'**
  String get errSqlNoDatabase;

  /// No description provided for @errSqlRights.
  ///
  /// In de, this message translates to:
  /// **'Der Datenbank-Benutzer darf das nicht. Er braucht Rechte zum Anlegen, Lesen und Schreiben der Tabellen.'**
  String get errSqlRights;

  /// No description provided for @errSqlTls.
  ///
  /// In de, this message translates to:
  /// **'Die verschlüsselte Verbindung (TLS) kam nicht zustande: Das Zertifikat ist ungültig oder der Server kann kein TLS.'**
  String get errSqlTls;

  /// No description provided for @errSqlConnect.
  ///
  /// In de, this message translates to:
  /// **'Keine Verbindung zur Datenbank. Stimmen Server und Port, und ist der Server erreichbar?'**
  String get errSqlConnect;

  /// No description provided for @errSqlServer.
  ///
  /// In de, this message translates to:
  /// **'Die Datenbank hat einen Fehler gemeldet (Code {code}).'**
  String errSqlServer(String code);

  /// No description provided for @discardTitle.
  ///
  /// In de, this message translates to:
  /// **'Nicht hochgeladene Änderungen löschen?'**
  String get discardTitle;

  /// No description provided for @discardBody.
  ///
  /// In de, this message translates to:
  /// **'{count, plural, =1{1 Änderung ist noch nicht hochgeladen. Sie gehört zu einem anderen Konto oder einer anderen Datenbank und wird beim Wechsel von diesem Gerät gelöscht.} other{{count} Änderungen sind noch nicht hochgeladen. Sie gehören zu einem anderen Konto oder einer anderen Datenbank und werden beim Wechsel von diesem Gerät gelöscht.}} Zum Hochladen zuerst wieder mit dem bisherigen Konto bzw. der bisherigen Datenbank verbinden.'**
  String discardBody(int count);

  /// No description provided for @discardConfirm.
  ///
  /// In de, this message translates to:
  /// **'Löschen und wechseln'**
  String get discardConfirm;

  /// No description provided for @startErrorTitle.
  ///
  /// In de, this message translates to:
  /// **'Die App konnte nicht starten'**
  String get startErrorTitle;

  /// No description provided for @startErrorBody.
  ///
  /// In de, this message translates to:
  /// **'Schließe die App und öffne sie neu. Bleibt der Fehler, hilft vielleicht ein Update. Fehler: {error}'**
  String startErrorBody(String error);

  /// Startfehler: Die lokale Datenbank ist von einer neueren App-Version (z. B. nach dem Zurückgehen auf eine ältere Version).
  ///
  /// In de, this message translates to:
  /// **'Die Daten auf diesem Gerät stammen von einer neueren Version der App. Installiere die neueste Version – die Daten bleiben bis dahin unverändert.'**
  String get startErrorTooNew;

  /// Update: Signatur der geladenen Datei passt nicht – Wiederholen hilft nicht.
  ///
  /// In de, this message translates to:
  /// **'Die geladene Datei ist nicht echt signiert und wurde verworfen. Lade die neue Version selbst von der Release-Seite.'**
  String get updateRejected;

  /// Fehlermeldung: Der Anmelde-Server hat mit einem Fehler ab 500 geantwortet (Projekt pausiert oder überlastet) – keine Netzwerkstörung beim Nutzer.
  ///
  /// In de, this message translates to:
  /// **'Der Server ist gerade nicht erreichbar oder überlastet. Bitte versuche es später erneut.'**
  String get errServerUnavailable;

  /// Optionen: Hinweis unter „Erinnerungen“, wenn das System Benachrichtigungen verweigert oder sie nicht starten.
  ///
  /// In de, this message translates to:
  /// **'Benachrichtigungen sind aus'**
  String get remindBlocked;

  /// No description provided for @remindBlockedSub.
  ///
  /// In de, this message translates to:
  /// **'Ohne Erlaubnis kommen keine Erinnerungen. Erlaube Benachrichtigungen für diese App in den Einstellungen des Geräts.'**
  String get remindBlockedSub;

  /// Hinweis beim Abmelden in den Optionen: Die lokalen Daten werden nicht gelöscht, aber nirgends mehr angezeigt.
  ///
  /// In de, this message translates to:
  /// **'Nach dem Abmelden bleiben die Daten an diesem Gerät. Widgets und Erinnerungen zeigen sie dann nicht mehr.'**
  String get signOutKeepsData;

  /// Screenreader: Bezeichnung und Wert, z. B. „Sprache: Deutsch“. Zeichensetzung je Sprache.
  ///
  /// In de, this message translates to:
  /// **'{label}: {value}'**
  String a11yLabelValue(String label, String value);

  /// Screenreader: Trenner zwischen Teilen einer Aufzählung (Titel, Kategorie, Zeit …).
  ///
  /// In de, this message translates to:
  /// **', '**
  String get a11yListSep;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['de', 'en', 'es', 'fr', 'it'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'it':
      return AppLocalizationsIt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
