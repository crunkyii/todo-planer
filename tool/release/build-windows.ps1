# Baut die Windows-App und ihren Installer.
#
#   pwsh tool/release/build-windows.ps1
#
# Ergebnis: build/dist/todo-planer-<Version>-setup.exe (Installer ohne Admin-Rechte). Braucht Inno Setup 6.
# Ein ganzes Release (Installer, APK und signierte latest.json) baut tool/release/build-release.ps1.
# Braucht PowerShell 7 (pwsh) und Flutter.
#
# Der Ordner, in dem gebaut wird, steht in den fertigen Dateien. Deshalb aus einem neutralen Ordner
# bauen (z. B. C:\src\todo-planer), nicht aus dem eigenen Benutzerordner.
#Requires -Version 7.0
param(
  # Trotzdem im Benutzerordner bauen (nur zum Ausprobieren, nicht zum Weitergeben).
  [switch]$AllowUserPath
)
$ErrorActionPreference = 'Stop'
# Push/Pop: eine offene Sitzung steht danach (auch nach einem Abbruch) wieder im alten Ordner.
Push-Location (Resolve-Path "$PSScriptRoot/../..")
trap { Pop-Location; break }

if (-not $AllowUserPath -and $env:USERPROFILE -and
    (Get-Location).Path.StartsWith($env:USERPROFILE, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Dieser Ordner liegt im Benutzerordner – sein Pfad stünde im Installer. Aus einem neutralen Ordner bauen (z. B. C:\src\todo-planer) oder -AllowUserPath.'
}

$line = Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)' | Select-Object -First 1
if (-not $line) { throw 'Keine Version in pubspec.yaml gefunden.' }
$version = $line.Matches[0].Groups[1].Value

$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 nicht gefunden (winget install JRSoftware.InnoSetup).' }

function Invoke-Step([string]$what, [scriptblock]$run) {
  Write-Host "== $what"
  & $run
  if ($LASTEXITCODE -ne 0) { throw "$what fehlgeschlagen." }
}

<<<<<<< HEAD
# Alte Dateien im Release-Ordner kämen sonst über {#SourceDir}\* mit in den Installer.
Remove-Item 'build/windows/x64/runner/Release' -Recurse -Force -ErrorAction SilentlyContinue
=======
# Der Installer nimmt alles aus dem Release-Ordner – Reste früherer Builds (DLL eines entfernten
# Plugins, alte EXE) kämen sonst mit. CMake räumt dort nur flutter_assets auf.
if (Test-Path 'build/windows/x64/runner/Release') { Remove-Item 'build/windows/x64/runner/Release' -Recurse -Force }
>>>>>>> e85b3e4 (fix(release): Build-Skripte räumen alte Stände weg und verlangen PowerShell 7)
Invoke-Step 'App bauen' { flutter build windows --release }

$source = Resolve-Path 'build/windows/x64/runner/Release'
$dist = New-Item -ItemType Directory -Force 'build/dist'
Invoke-Step 'Installer bauen' {
  & $iscc /Qp "/DAppVersion=$version" "/DSourceDir=$source" "/DOutputDir=$($dist.FullName)" tool\release\installer.iss
}

Write-Host "Fertig: $(Join-Path $dist.FullName "todo-planer-$version-setup.exe")"
Pop-Location
