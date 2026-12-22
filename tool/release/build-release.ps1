# Baut ein ganzes Release: Windows-Installer, Android-APK und die signierte latest.json fürs Auto-Update.
#
#   pwsh tool/release/build-release.ps1
#
# Ergebnis in build/dist/ – alle drei Dateien gehören an das GitHub-Release mit dem Tag v<Version>:
#   todo-planer-<Version>-setup.exe   Windows-Installer
#   todo-planer-<Version>.apk         Android-App
#   latest.json                       zeigt auf beide, mit je einer Signatur
#
# Braucht PowerShell 7 (pwsh, nicht powershell.exe), Flutter, Java 17, die Android-SDK-Build-Tools
# (apksigner), Inno Setup 6, android/key.properties (Release-Schlüssel der APK) und den privaten
# Signier-Schlüssel fürs Update (einmalig: dart run tool/release/sign.dart keygen).
#
# Der Ordner, in dem gebaut wird, steht in den fertigen Dateien. Deshalb aus einem neutralen Ordner
# bauen (z. B. C:\src\todo-planer), nicht aus dem eigenen Benutzerordner.
#Requires -Version 7.0
param(
  # Trotzdem im Benutzerordner bauen (nur zum Ausprobieren, nicht für ein echtes Release).
  [switch]$AllowUserPath,
  # Ohne die Prüfungen vor dem Bauen (nur zum Ausprobieren, nicht für ein echtes Release): keine offenen
  # Änderungen, ein vorhandener Tag v<Version> zeigt auf den aktuellen Commit, geänderte Widgets am Handy
  # getestet, pubspec.lock, analyze, Android-Lint, test.
  [switch]$SkipChecks,
  # Bestätigt, dass geänderte Startbildschirm-Widgets am Handy getestet sind (siehe docs/tests.md).
  # Ein Schalter statt einer Rückfrage, weil das Skript auch unbeaufsichtigt läuft.
  [switch]$WidgetGetestet
)
$ErrorActionPreference = 'Stop'
Push-Location (Resolve-Path "$PSScriptRoot/../..")
trap { Pop-Location; break }

if (-not $AllowUserPath -and $env:USERPROFILE -and
    (Get-Location).Path.StartsWith($env:USERPROFILE, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Dieser Ordner liegt im Benutzerordner – sein Pfad stünde in den Release-Dateien. Aus einem neutralen Ordner bauen (z. B. C:\src\todo-planer).'
}

# Reste eines früheren oder abgebrochenen Laufs (alte latest.json neben neuen Dateien) weg –
# latest.json entsteht so nur, wenn dieser Lauf bis zum Signieren kommt.
if (Test-Path 'build/dist') { Remove-Item 'build/dist' -Recurse -Force }

$line = Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)' | Select-Object -First 1
if (-not $line) { throw 'Keine Version in pubspec.yaml gefunden.' }
$version = $line.Matches[0].Groups[1].Value

function Invoke-Step([string]$what, [scriptblock]$run) {
  Write-Host "== $what"
  & $run
  if ($LASTEXITCODE -ne 0) { throw "$what fehlgeschlagen." }
}

# Was das Aussehen oder Verhalten der Startbildschirm-Widgets bestimmt. Ihre Ressourcen heißen alle widget_*.
$widgetPaths = @(
  'android/app/src/main/kotlin/at/todoliste/todo_liste/widgets'
  ':(glob)android/app/src/main/res/**/widget_*'
  # Kanal, über den die App die Widgets neu zeichnen lässt, und die Einträge der Widgets.
  'android/app/src/main/kotlin/at/todoliste/todo_liste/MainActivity.kt'
  'android/app/src/main/AndroidManifest.xml'
  'lib/screens/widget_config_screen.dart'
  'lib/services/home_widgets.dart'
  'lib/services/widget_config.dart'
)

# Kein Test am PC zeigt, ob ColorOS ein schon platziertes Widget aktualisiert. Hat sich seit dem letzten
# Release etwas an den Widgets geändert, geht es deshalb nur mit -WidgetGetestet weiter.
function Assert-WidgetTested {
  # Der Tag der Version, die gerade gebaut wird, kann schon auf HEAD liegen – er zählt nicht als Vorgänger.
  $previous = git describe --tags --abbrev=0 --match 'v[0-9]*' --exclude "v$version" HEAD 2>$null
  if ($previous) {
    $changed = @(git diff --name-only --no-renames $previous HEAD -- $widgetPaths)
    $since = "seit $previous geändert"
  } else {
    # Ohne früheren Tag (erstes Release oder Tags nicht geholt) gibt es keinen Vergleich: alles gilt als neu.
    $changed = @(git ls-files -- $widgetPaths)
    $since = 'ohne früheren Release-Tag zum Vergleichen (git fetch --tags?)'
  }
  if ($LASTEXITCODE -ne 0) { throw 'Die Änderungen an den Widgets ließen sich nicht ermitteln (git).' }
  if (-not $changed) { return }
  if ($WidgetGetestet) {
    Write-Host "== Widgets: $since, laut -WidgetGetestet am Handy getestet"
    return
  }
  # Ausgeben statt in den Fehler packen: PowerShell zieht dessen Zeilenumbrüche zusammen.
  Write-Host @"
Startbildschirm-Widgets $since – erst am Handy testen:
$(($changed | ForEach-Object { "  $_" }) -join "`n")

Auf dem Oppo (ColorOS) an einem SCHON PLATZIERTEN Widget:
  1. eine Einstellung des Widgets ändern, zum Startbildschirm gehen – die Änderung ist zu sehen
  2. eine Aufgabe anlegen, zum Startbildschirm gehen – die Aufgabe ist zu sehen
Eine Neuinstallation zählt nicht: Sie baut das Widget frisch auf und verdeckt Fehler beim Aktualisieren.

Danach noch einmal mit -WidgetGetestet starten.
"@
  throw 'Geänderte Startbildschirm-Widgets sind noch nicht am Handy getestet (-WidgetGetestet).'
}

$commit = (git rev-parse --short HEAD)
if (-not $SkipChecks) {
  if (git status --porcelain) { throw 'Der Arbeitsordner hat offene Änderungen – erst committen (das Release muss zu einem Commit passen).' }
  $tagged = git rev-parse -q --verify "refs/tags/v$version^{commit}"
  if ($tagged -and $tagged -ne (git rev-parse HEAD)) { throw "Der Tag v$version zeigt nicht auf den aktuellen Commit $commit." }
  Assert-WidgetTested
  Invoke-Step 'Abhängigkeiten' { flutter pub get --enforce-lockfile }
  Invoke-Step 'Analyse' { flutter analyze }
  # Debug-Variante: braucht keinen Release-Schlüssel. gradlew und local.properties legt flutter erst an.
  Invoke-Step 'Android vorbereiten' { flutter build apk --debug --config-only }
  Invoke-Step 'Android-Lint' { & ./android/gradlew.bat -p android :app:lintDebug }
  Invoke-Step 'Tests' { flutter test }
}

# Die App aktualisiert sich nur, wenn sie mit dem Release-Schlüssel signiert ist – und Android nimmt
# nur eine APK mit derselben Signatur an. Eine anders signierte APK darf also nie ins Release.
# Vor den Builds geprüft, damit ein fehlendes Werkzeug nicht erst nach Minuten auffällt.
$cert = Select-String -Path lib/services/update_manifest.dart -CaseSensitive -Pattern "releaseCertSha256 = '([0-9a-f]{64})'" | Select-Object -First 1
if (-not $cert) { throw 'Kein releaseCertSha256 in lib/services/update_manifest.dart gefunden.' }
$expected = $cert.Matches[0].Groups[1].Value
$sdk = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk") |
  Where-Object { $_ -and (Test-Path "$_\build-tools") } | Select-Object -First 1
$apksigner = if ($sdk) {
  Get-ChildItem "$sdk\build-tools\*\apksigner.bat" | Sort-Object { [version]($_.Directory.Name -replace '[^\d.]') } |
    Select-Object -Last 1
}
if (-not $apksigner) { throw 'apksigner nicht gefunden (Android SDK Build-Tools).' }

Invoke-Step 'Windows' { & "$PSScriptRoot/build-windows.ps1" -AllowUserPath:$AllowUserPath }
Invoke-Step 'Android-APK bauen' { flutter build apk --release }

$dist = (Resolve-Path 'build/dist').Path
$installer = Join-Path $dist "todo-planer-$version-setup.exe"
$apk = Join-Path $dist "todo-planer-$version.apk"
Copy-Item 'build/app/outputs/flutter-apk/app-release.apk' $apk -Force

$certs = & $apksigner.FullName verify --print-certs $apk
if ($LASTEXITCODE -ne 0) { throw 'Die APK hat keine gültige Signatur.' }
$digests = @($certs | Select-String -CaseSensitive 'certificate SHA-256 digest: ([0-9a-f]{64})' | ForEach-Object { $_.Matches[0].Groups[1].Value })
if ($digests.Count -ne 1 -or $digests[0] -cne $expected) {
  throw 'Die APK ist nicht mit dem Release-Schlüssel signiert (releaseCertSha256 in lib/services/update_manifest.dart).'
}

Invoke-Step 'Signieren' { dart run tool/release/sign.dart sign $installer $version $apk }

if ($AllowUserPath -or $SkipChecks) {
  Write-Warning 'PROBE-BUILD (-AllowUserPath/-SkipChecks) – diese Dateien nicht veröffentlichen.'
} else {
  Write-Host "Fertig (Commit $commit) – an das Release v$version hängen:"
}
Write-Host "  $installer"
Write-Host "  $apk"
Write-Host "  $(Join-Path $dist 'latest.json')"
Pop-Location
