# Set the native Windows title bar caption and program icon from the repository.
# Run after flutter create --platforms=windows . and before flutter build.
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$pubspec = Join-Path $projectRoot 'pubspec.yaml'
$mainCpp = Join-Path $projectRoot 'windows/runner/main.cpp'
if (-not (Test-Path $mainCpp)) {
    throw "Windows runner missing: $mainCpp. Run flutter create --platforms=windows . first."
}
$versionMatch = Select-String -Path $pubspec -Pattern '^version:\s*([^+\s]+)' | Select-Object -First 1
if (-not $versionMatch) { throw "No app version found in pubspec.yaml" }
$version = $versionMatch.Matches[0].Groups[1].Value
$source = [System.IO.File]::ReadAllText($mainCpp)
$pattern = 'window\.Create\(L"[^"]+",\s*origin,\s*size\)'
$replacement = 'window.Create(L"MP3 by Glasi v' + $version + '", origin, size)'
if (-not [regex]::IsMatch($source, $pattern)) {
    throw "Could not find the Windows window.Create caption in main.cpp"
}
$updated = [regex]::Replace($source, $pattern, $replacement, 1)
# Install the pre-window instance guard into the generated runner.
$guardSource = Join-Path $projectRoot 'installer/windows/native/glasi_single_instance.h'
$guardTarget = Join-Path $projectRoot 'windows/runner/glasi_single_instance.h'
Copy-Item -LiteralPath $guardSource -Destination $guardTarget -Force
if ($updated -notmatch 'glasi_single_instance\.h') {
    $updated = '#include "glasi_single_instance.h"' + [Environment]::NewLine + $updated
}
if ($updated -notmatch 'glasi::AcquireOrForward') {
    $entryPattern = '(?s)(int\s+APIENTRY\s+wWinMain\s*\([^{}]*?\)\s*\{)'
    if (-not [regex]::IsMatch($updated, $entryPattern)) {
        throw 'Could not find native Windows entry point for single instance guard'
    }
    $guard = @'

  const auto glasi_launch = glasi::AcquireOrForward(GetCommandLineArguments());
  if (glasi_launch == glasi::LaunchResult::forwarded) return EXIT_SUCCESS;
  if (glasi_launch == glasi::LaunchResult::failed) {
    MessageBoxW(nullptr, L"Datei konnte nicht an den laufenden Player uebergeben werden.",
                L"MP3 by Glasi", MB_OK | MB_ICONERROR);
    return EXIT_FAILURE;
  }

'@
    $updated = [regex]::Replace($updated, $entryPattern, ('${1}' + $guard), 1)
}
if ($updated.IndexOf('glasi::AcquireOrForward') -gt $updated.IndexOf('FlutterWindow window')) {
    throw 'Single instance guard must precede Flutter window construction.'
}
if ($updated -ne $source) {
    [System.IO.File]::WriteAllText($mainCpp, $updated, [System.Text.UTF8Encoding]::new($false))
}
Write-Host "Windows title bar: MP3 by Glasi v$version"

# Keep the branding source outside the generated Windows runner tree.
$iconSource = Join-Path $projectRoot 'installer/windows/branding/app_icon.ico'
$iconTarget = Join-Path $projectRoot 'windows/runner/resources/app_icon.ico'
if (-not (Test-Path -LiteralPath $iconSource -PathType Leaf)) {
    throw "Branding icon is missing: $iconSource"
}
$iconFolder = Split-Path -Parent $iconTarget
if (-not (Test-Path -LiteralPath $iconFolder -PathType Container)) {
    throw "Windows runner resources are missing: $iconFolder"
}
if (-not (Test-Path -LiteralPath $iconTarget -PathType Leaf) -or
    (Get-FileHash -LiteralPath $iconSource).Hash -ne (Get-FileHash -LiteralPath $iconTarget).Hash) {
    Copy-Item -LiteralPath $iconSource -Destination $iconTarget -Force
}
if ((Get-FileHash -LiteralPath $iconSource).Hash -ne (Get-FileHash -LiteralPath $iconTarget).Hash) {
    throw 'Windows program icon verification failed.'
}
Write-Host 'Windows program icon: Glasi branding verified.'
