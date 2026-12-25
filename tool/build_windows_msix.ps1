[CmdletBinding()]
param(
    [ValidateSet('validation', 'store')][string]$Mode = 'validation',
    [string]$PackageName = '',
    [string]$Publisher = '',
    [string]$PublisherDisplayName = '',
    [string]$DisplayName = 'MP3 by Glasi',
    [string]$PackageVersion = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$release = Join-Path $root 'build\windows\x64\runner\Release'
$template = Join-Path $root 'installer\windows\msix\AppxManifest.xml'
$iconPath = Join-Path $root 'android\app\src\main\res\mipmap-xxxhdpi\ic_launcher.png'
$output = Join-Path $root 'dist\msix'

if (-not (Test-Path -LiteralPath (Join-Path $release 'mp3_by_glasi.exe') -PathType Leaf)) {
    throw 'Windows release executable is missing. Run flutter build windows --release first.'
}
foreach ($relative in @('flutter_windows.dll', 'data\flutter_assets', 'data\app.so')) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $relative))) {
        throw "Required Flutter release component missing: $relative"
    }
}

# The validation identity cannot accidentally be submitted under a real identity.
if ($Mode -eq 'validation') {
    $PackageName = 'Glasi.MP3ByGlasi.Validation'
    $Publisher = 'CN=Glasi MSIX Validation'
    $PublisherDisplayName = 'Glasi MSIX Validation'
} else {
    # Public manifest identity assigned by Microsoft Partner Center.
    $identityPath = Join-Path $root 'installer\windows\msix\store-identity.json'
    $registered = Get-Content -LiteralPath $identityPath -Raw | ConvertFrom-Json
    if ((-not [string]::IsNullOrWhiteSpace($PackageName) -and $PackageName -cne $registered.packageName) -or
        (-not [string]::IsNullOrWhiteSpace($Publisher) -and $Publisher -cne $registered.publisher) -or
        (-not [string]::IsNullOrWhiteSpace($PublisherDisplayName) -and $PublisherDisplayName -cne $registered.publisherDisplayName) -or
        $DisplayName -cne $registered.displayName) {
        throw 'Store package identity must exactly match the registered product.'
    }
    $PackageName = $registered.packageName
    $Publisher = $registered.publisher
    $PublisherDisplayName = $registered.publisherDisplayName
    $DisplayName = $registered.displayName
    if ([string]::IsNullOrWhiteSpace($PackageName) -or
        [string]::IsNullOrWhiteSpace($Publisher) -or
        [string]::IsNullOrWhiteSpace($PublisherDisplayName) -or
        $PackageName -eq 'Glasi.MP3ByGlasi.Validation' -or
        $Publisher -eq 'CN=Glasi MSIX Validation') {
        throw 'A real registered Store identity is required.'
    }
}
if ($PackageName -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]{2,49}$' -or
    $Publisher -notmatch '^CN=' -or
    [string]::IsNullOrWhiteSpace($DisplayName)) {
    throw 'Invalid package identity or display name.'
}

# Store reserves the fourth segment and requires the first segment to be positive.
# Keep the package version independent of the displayed Flutter version (0.x).
if ([string]::IsNullOrWhiteSpace($PackageVersion)) {
    $line = Get-Content -LiteralPath (Join-Path $root 'pubspec.yaml') |
        Where-Object { $_ -match '^version:\s*\d+\.\d+\.\d+\+\d+\s*$' } |
        Select-Object -First 1
    if (-not $line -or $line -notmatch '\+(\d+)\s*$') {
        throw 'Could not derive the Store version from pubspec.yaml build number.'
    }
    $PackageVersion = "1.0.$($Matches[1]).0"
}
if ($PackageVersion -notmatch '^[1-9]\d*\.\d+\.\d+\.0$') {
    throw 'Use a four-part Store version such as 1.0.49.0 (final position must be 0).'
}
foreach ($part in $PackageVersion.Split('.')) {
    if ([uint64]$part -gt 65535) { throw 'MSIX version segments must be at most 65535.' }
}

$kitsBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$sdk = Get-ChildItem -LiteralPath $kitsBin -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'x64\makeappx.exe')) } |
    Sort-Object { [version]$_.Name } -Descending |
    Select-Object -First 1
if (-not $sdk) { throw 'Windows 10/11 SDK MakeAppx.exe not found.' }
$makeAppx = Join-Path $sdk.FullName 'x64\makeappx.exe'

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("glasi-msix-" + [guid]::NewGuid().ToString('N'))
$staging = Join-Path $work 'stage'
$verify = Join-Path $work 'verify'
New-Item -ItemType Directory -Path $staging -Force | Out-Null
try {
    Copy-Item -Path (Join-Path $release '*') -Destination $staging -Recurse -Force
    $assets = Join-Path $staging 'Assets'
    New-Item -ItemType Directory -Path $assets -Force | Out-Null

    # Reuse the repository's existing launcher icon; no third-party art.
    Add-Type -AssemblyName System.Drawing
    $image = [System.Drawing.Image]::FromFile($iconPath)
    try {
        foreach ($asset in @(@('StoreLogo.png', 50), @('Square150x150Logo.png', 150), @('Square44x44Logo.png', 44))) {
            $size = [int]$asset[1]
            $bitmap = [System.Drawing.Bitmap]::new($size, $size)
            try {
                $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
                try {
                    $graphics.Clear([System.Drawing.Color]::Transparent)
                    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $graphics.DrawImage($image, 0, 0, $size, $size)
                } finally { $graphics.Dispose() }
                $bitmap.Save((Join-Path $assets $asset[0]), [System.Drawing.Imaging.ImageFormat]::Png)
            } finally { $bitmap.Dispose() }
        }
    } finally { $image.Dispose() }

    [xml]$manifest = Get-Content -LiteralPath $template -Raw
    $identity = $manifest.Package.Identity
    $identity.SetAttribute('Name', $PackageName)
    $identity.SetAttribute('Publisher', $Publisher)
    $identity.SetAttribute('Version', $PackageVersion)
    $manifest.Package.Properties.DisplayName = $DisplayName
    $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
    $visualElements = $manifest.GetElementsByTagName('VisualElements', 'http://schemas.microsoft.com/appx/manifest/uap/windows10')[0]
    $visualElements.SetAttribute('DisplayName', $DisplayName)
    $manifest.Save((Join-Path $staging 'AppxManifest.xml'))

    New-Item -ItemType Directory -Path $output -Force | Out-Null
    $suffix = if ($Mode -eq 'store') { 'STORE-UNSIGNED' } else { 'VALIDATION-UNSIGNED' }
    $package = Join-Path $output "MP3-by-Glasi-$PackageVersion-x64-$suffix.msix"

    # Let the SDK validate the manifest and content; never use /nv.
    & $makeAppx pack /d $staging /p $package /o
    if ($LASTEXITCODE -ne 0) { throw "MakeAppx pack failed ($LASTEXITCODE)." }
    & $makeAppx unpack /p $package /d $verify /o
    if ($LASTEXITCODE -ne 0) { throw "MakeAppx unpack failed ($LASTEXITCODE)." }
    [xml]$packed = Get-Content -LiteralPath (Join-Path $verify 'AppxManifest.xml') -Raw
    if ($packed.Package.Identity.GetAttribute('Name') -ne $PackageName -or
        $packed.Package.Identity.GetAttribute('Publisher') -ne $Publisher -or
        $packed.Package.Identity.GetAttribute('Version') -ne $PackageVersion) {
        throw 'Package identity verification failed.'
    }
    # The entire native build (including plugin DLLs and media libraries) must
    # survive packing. Compare every staged file byte-for-byte after unpacking.
    foreach ($file in Get-ChildItem -LiteralPath $staging -Recurse -File) {
        $relative = $file.FullName.Substring($staging.Length + 1)
        if ($relative -eq 'AppxManifest.xml') { continue }
        $unpacked = Join-Path $verify $relative
        if (-not (Test-Path -LiteralPath $unpacked -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne
            (Get-FileHash -LiteralPath $unpacked -Algorithm SHA256).Hash) {
            throw "Package integrity check failed for $relative"
        }
    }
    if (Test-Path -LiteralPath (Join-Path $verify 'AppxSignature.p7x')) {
        throw 'Unexpected signature: this pipeline produces unsigned packages only.'
    }

    $inventory = Get-ChildItem -LiteralPath $staging -Recurse -File |
        Where-Object { $_.Extension -in @('.exe', '.dll') } |
        ForEach-Object {
            $status = Get-AuthenticodeSignature -LiteralPath $_.FullName
            [pscustomobject]@{
                File = $_.FullName.Substring($staging.Length + 1)
                SignatureStatus = $status.Status.ToString()
                SHA256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
            }
        }
    $inventory | Export-Csv -LiteralPath "$package.binaries.csv" -NoTypeInformation -Encoding UTF8
    $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash
    "$hash  $([System.IO.Path]::GetFileName($package))" |
        Set-Content -LiteralPath "$package.sha256" -Encoding ASCII
    Write-Host "Created $package"
    Write-Host 'Unsigned package: not an end-user installer. Store submission requires certification and Microsoft signing.'
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
