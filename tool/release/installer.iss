; Windows-Installer für den ToDo Planer (Inno Setup 6).
;
; Installiert nur für den angemeldeten Benutzer nach %LOCALAPPDATA%\Programs – ohne Admin-Rechte
; und ohne UAC-Abfrage. Gebaut wird er über tool/release/build-windows.ps1:
;
;   ISCC /DAppVersion=1.1.0 /DSourceDir=<Release-Ordner> /DOutputDir=<Ziel> tool\release\installer.iss

#ifndef AppVersion
  #error AppVersion fehlt (/DAppVersion=1.2.3)
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\dist"
#endif

#define AppName "ToDo Planer"
#define AppExe "todo_planer.exe"

[Setup]
; Diese Kennung nie ändern – daran erkennt Windows, dass ein Update dieselbe App ist.
AppId={{05A26CFA-8F63-4FF5-B1B1-464B5AAC30F1}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=crunkyii
AppPublisherURL=https://github.com/crunkyii/todo-planer
AppSupportURL=https://github.com/crunkyii/todo-planer/issues
AppUpdatesURL=https://github.com/crunkyii/todo-planer/releases
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\{#AppName}
DisableDirPage=yes
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
LicenseFile=..\..\LICENSE
Compression=lzma2
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename=todo-planer-{#AppVersion}-setup
; Läuft die App noch (Update aus der App heraus), wird sie geschlossen statt mit einem Fehler abzubrechen.
CloseApplications=yes
RestartApplications=no
; Beim Installieren die Sprache wählen; sie gilt danach auch für die App (install-language.txt).
ShowLanguageDialog=yes

[Languages]
; Passt die Windows-Sprache zu keiner, nimmt Inno den ersten Eintrag – wie die App: Englisch.
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
; checkedonce: Beim Update (auch dem stillen aus der App) nicht wieder angehakt – ein gelöschtes
; Desktop-Symbol kommt so nicht zurück, ein vorhandenes bleibt.
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: checkedonce

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; Links wie todoplaner://add öffnen die App (z. B. aus dem Launcher Flick, docs/funktionen.md).
; Nur für den angemeldeten Benutzer; die Deinstallation entfernt den Eintrag wieder.
Root: HKCU; Subkey: "Software\Classes\todoplaner"; ValueType: string; ValueName: ""; ValueData: "URL:{#AppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\todoplaner"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\todoplaner\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"",0"
Root: HKCU; Subkey: "Software\Classes\todoplaner\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"" ""%1"""

[Run]
; Nach der Installation starten – auch beim stillen Update, damit die App gleich wieder da ist.
; Ohne Visual-C++-Laufzeit startete sie nicht (Fehler „VCRUNTIME140_1.dll“), dann nicht starten.
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall; Check: VcRuntimePresent

[CustomMessages]
; Die App braucht die Visual-C++-Laufzeit von Microsoft; sie wird nicht mitgeliefert.
de.VcMissing=Für den {#AppName} fehlt auf diesem PC die „Microsoft Visual C++ Redistributable (x64)“. Ohne sie startet die App nicht.%n%nDie Download-Seite von Microsoft jetzt öffnen? Nach deren Installation die App einfach starten.
en.VcMissing={#AppName} needs the "Microsoft Visual C++ Redistributable (x64)", which is missing on this PC. Without it the app does not start.%n%nOpen Microsoft's download page now? After installing it, just start the app.
es.VcMissing=A este PC le falta el «Microsoft Visual C++ Redistributable (x64)» que necesita {#AppName}. Sin él, la app no se inicia.%n%n¿Abrir ahora la página de descarga de Microsoft? Después de instalarlo, simplemente inicia la app.
fr.VcMissing=Il manque sur ce PC le « Microsoft Visual C++ Redistributable (x64) » dont {#AppName} a besoin. Sans lui, l’app ne démarre pas.%n%nOuvrir maintenant la page de téléchargement de Microsoft ? Après l’installation, il suffit de lancer l’app.
it.VcMissing=Su questo PC manca il «Microsoft Visual C++ Redistributable (x64)» richiesto da {#AppName}. Senza di esso l’app non si avvia.%n%nAprire ora la pagina di download di Microsoft? Dopo averlo installato, basta avviare l’app.
; Eine neuere Version ist schon installiert: Die ältere App kann deren Daten nicht öffnen.
de.NewerInstalled=Installiert ist schon die neuere Version %1 von {#AppName}. Die ältere Version %2 kann deren Daten nicht öffnen.%n%nTrotzdem installieren?
en.NewerInstalled=The newer version %1 of {#AppName} is already installed. The older version %2 cannot open its data.%n%nInstall anyway?
es.NewerInstalled=Ya está instalada la versión más reciente %1 de {#AppName}. La versión anterior %2 no puede abrir sus datos.%n%n¿Instalar de todos modos?
fr.NewerInstalled=La version plus récente %1 de {#AppName} est déjà installée. L’ancienne version %2 ne peut pas ouvrir ses données.%n%nInstaller quand même ?
it.NewerInstalled=È già installata la versione più recente %1 di {#AppName}. La versione precedente %2 non può aprire i suoi dati.%n%nInstallare comunque?
; Beim Deinstallieren läuft die App noch (ihre Dateien wären gesperrt).
de.AppRunning=Der {#AppName} läuft noch. Bitte die App schließen und dann „Wiederholen“ wählen.
en.AppRunning={#AppName} is still running. Please close the app, then choose "Retry".
es.AppRunning={#AppName} sigue abierto. Cierra la app y elige «Reintentar».
fr.AppRunning={#AppName} est encore ouvert. Ferme l’app, puis choisis « Réessayer ».
it.AppRunning={#AppName} è ancora in esecuzione. Chiudi l’app e poi scegli «Riprova».
; Frage bei der Deinstallation: auch die Daten der App löschen (Standard: nein).
de.DeleteData=Auch deine Aufgaben, Einstellungen und die Anmeldung auf diesem PC löschen?%n%nOhne Löschen sind sie bei einer neuen Installation wieder da. Daten in deiner Supabase-Datenbank bleiben in jedem Fall erhalten.
en.DeleteData=Also delete your tasks, settings and sign-in on this PC?%n%nIf you keep them, they are back after a new installation. Data in your Supabase database is kept either way.
es.DeleteData=¿Borrar también tus tareas, ajustes y el inicio de sesión en este PC?%n%nSi los conservas, volverán tras una nueva instalación. Los datos de tu base de datos de Supabase se conservan en cualquier caso.
fr.DeleteData=Supprimer aussi tes tâches, réglages et la connexion sur ce PC ?%n%nSi tu les gardes, ils seront de retour après une nouvelle installation. Les données de ta base Supabase sont conservées dans tous les cas.
it.DeleteData=Eliminare anche le tue attività, impostazioni e l’accesso su questo PC?%n%nSe li conservi, torneranno dopo una nuova installazione. I dati nel tuo database Supabase restano comunque.

[InstallDelete]
; Vor einem Update die Dateien der alten Version entfernen, die es in der neuen nicht mehr gibt
; (nur Programmdateien – die Aufgaben liegen nicht im Programmordner).
Type: filesandordirs; Name: "{app}\data"
; Bis Version 1.1.0 hieß die App „Todo-Planer“ und das Programm todo_liste.exe.
Type: files; Name: "{app}\todo_liste.exe"
Type: files; Name: "{autoprograms}\Todo-Planer.lnk"
Type: files; Name: "{autodesktop}\Todo-Planer.lnk"

[UninstallDelete]
Type: files; Name: "{app}\install-language.txt"

[Code]
function AllowSetForegroundWindow(dwProcessId: Cardinal): Boolean;
  external 'AllowSetForegroundWindow@user32.dll stdcall';

// Die Visual-C++-Laufzeit (x64), gegen die Flutter und die Plugins gebaut sind. {sys} ist im
// 64-Bit-Modus System32 mit den 64-Bit-DLLs.
function VcRuntimePresent: Boolean;
begin
  Result := FileExists(ExpandConstant('{sys}\vcruntime140.dll'))
    and FileExists(ExpandConstant('{sys}\vcruntime140_1.dll'))
    and FileExists(ExpandConstant('{sys}\msvcp140.dll'));
end;

// Fehlt die Laufzeit, vor dem Installieren darauf hinweisen und die offizielle Download-Seite
// anbieten – sonst liefe die Installation durch und die App startete still nicht. Beim stillen
// Update fragt nichts (wer die App schon benutzt, hat die Laufzeit).
// Version aus dem Deinstallations-Eintrag einer schon installierten App ('' = keine).
function InstalledVersion: String;
begin
  Result := '';
  RegQueryStringValue(HKA, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\' +
    ExpandConstant('{#SetupSetting("AppId")}') + '_is1', 'DisplayVersion', Result);
end;

// Ist schon eine neuere Version installiert, vor dem Rückschritt warnen (Standard: abbrechen). Das
// stille Update der App startet nur neuere Installer und ist davon nie betroffen.
function NewerInstalled: Boolean;
var
  Have, Want: Int64;
begin
  Result := StrToVersion(InstalledVersion, Have) and StrToVersion('{#AppVersion}', Want)
    and (ComparePackedVersion(Have, Want) > 0);
end;

function InitializeSetup: Boolean;
var
  ErrorCode: Integer;
  Question: String;
begin
  Result := True;
  if NewerInstalled then begin
    Question := FmtMessage(CustomMessage('NewerInstalled'), [InstalledVersion, '{#AppVersion}']);
    Result := SuppressibleMsgBox(Question, mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES;
    if not Result then Exit;
  end;
  if VcRuntimePresent then Exit;
  if SuppressibleMsgBox(CustomMessage('VcMissing'), mbConfirmation, MB_YESNO, IDNO) = IDYES then
    ShellExec('open', 'https://aka.ms/vs/17/release/vc_redist.x64.exe', '', '', SW_SHOWNORMAL, ewNoWait, ErrorCode);
end;

// Die App, die der Installer am Ende startet, darf ihr Fenster nach vorne holen. Ihr Fenster
// erscheint erst, wenn der Installer schon beendet ist – ohne diese Erlaubnis bliebe es im
// Hintergrund und blinkte nur in der Taskleiste. $FFFFFFFF = ASFW_ANY.
//
// Nach dem Kopieren: die gewählte Setup-Sprache (de, en, es, fr, it) neben das Programm legen.
// Die App nimmt sie beim ersten Start (lib/data/settings_store.dart, installerLang).
procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    SaveStringToFile(ExpandConstant('{app}\install-language.txt'), ActiveLanguage, False);
  if (CurStep = ssPostInstall) or (CurStep = ssDone) then
    AllowSetForegroundWindow($FFFFFFFF);
end;

// Deinstallieren, während die App läuft: Programmdateien wären gesperrt und blieben liegen,
// der Link todoplaner:// wäre aber schon weg. Darum erst zum Schließen auffordern. Den Mutex legt
// windows/runner/single_instance.cpp an. Nicht AppMutex in [Setup]: das gälte auch fürs stille
// Update, bei dem sich die App erst kurz nach dem Start des Installers beendet.
function InitializeUninstall: Boolean;
begin
  Result := True;
  while CheckForMutexes('Local\ToDoPlaner.SingleInstance') do
    if SuppressibleMsgBox(CustomMessage('AppRunning'), mbError, MB_RETRYCANCEL, IDCANCEL) = IDCANCEL then
    begin
      Result := False;
      Exit;
    end;
end;

// Deinstallation: Die App-Daten liegen außerhalb des Programmordners und bleiben sonst liegen –
// Datenbank (lib/data/db_location.dart), Einstellungen samt Anmeldung (%APPDATA%, Ordner aus
// CompanyName/ProductName in windows/runner/Runner.rc) und der Flick-Export. Nur auf Nachfrage
// löschen; bei stiller Deinstallation bleibt alles.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep <> usPostUninstall then Exit;
  if UninstallSilent then Exit;
  if MsgBox(CustomMessage('DeleteData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) <> IDYES then Exit;
  DelTree(ExpandConstant('{localappdata}\at.todoliste\todo_liste'), True, True, True);
  DelTree(ExpandConstant('{userappdata}\at.todoliste\todo_liste'), True, True, True);
  DelTree(ExpandConstant('{localappdata}\ToDo Planer\Flick'), True, True, True);
end;
